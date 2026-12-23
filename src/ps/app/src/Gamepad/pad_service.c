#include "Gamepad/pad_service.h"
#include "Gamepad/pad_hid.h"
#include "Gamepad/pad_profile.h"
#include "Gamepad/pad_catalog.h"
#include "Gamepad/pad_wire.h"
#include "Input/Inc/ps_xinput_xbox360.h"
#include <stdio.h>
#include <string.h>

#ifndef PAD_HOST_TEST
#include "FreeRTOS.h"
#include "task.h"
#include "ps_log.h"
#define LOCK() taskENTER_CRITICAL()
#define UNLOCK() taskEXIT_CRITICAL()
#else
#define LOCK() ((void)0)
#define UNLOCK() ((void)0)
#define PsLog_Printf printf
#endif

/* Only the hub task compiles descriptors. The input owner takes a private
 * copy. A device that went away while queued cannot borrow the next plan. */
static PadHid staging,active;
static uint32_t ticket;
static uint8_t descriptor[2048];
static uint16_t desc_len;
static PadTrace trace,snapshot;
static uint8_t exporting; /* Snapshot stays owned by storage even across unplug. */
static struct {
    PadView view;
    PadJob job;
    PadProfile defaults;
    PadRaw raw;
    uint8_t protocol,synthetic,send,waiting,low_confidence;
    uint8_t draft[10],ready,release;
    uint8_t stick[2];
    int16_t neutral[8];
    uint8_t have_report,builtin;
    PadCalibration trial;
} pad;

int PadService_Probe(PsAppInputUsbDeviceInfo *d,const uint8_t *desc,size_t n) {
    if(!d || !(d->ep_in_addr&0x80) || !(d->ep_in_addr&15)) return 0;
    unsigned rule=PadCatalog_Driver(d->vendor_id,d->product_id);
    d->protocol_id=0;
    d->descriptor_crc=d->probe_token=0;
    if(d->interface_class==0xff && d->interface_subclass==0x47 &&
       d->interface_protocol==0xd0 && !d->interface_number && d->vendor_id==0x045e &&
       rule==PAD_GIP && (!d->ep_in_mps || d->ep_in_mps>=18)) {
        d->protocol_id=PAD_GIP;
        return 1;
    }
    if(d->interface_class!=3 || !desc || !n || n>2048) return 0;
    static PadHid scratch;
    if(PadHid_Compile(&scratch,desc,n)!=1 ||
       (d->ep_in_mps && scratch.max_bytes>d->ep_in_mps)) return 0;
    d->descriptor_crc=PadProfile_Crc(desc,n);
    d->protocol_id=PAD_HID;
    if((rule==PAD_DS4 || rule==PAD_DUALSENSE) && scratch.numbered && scratch.max_bytes==64)
        d->protocol_id=(uint8_t)rule;
    LOCK();
    staging=scratch;
    memcpy(descriptor,desc,n);
    desc_len=(uint16_t)n;
    if(++ticket==0) ++ticket;
    d->probe_token=ticket;
    UNLOCK();
    return 1;
}

static void sync_view(void) {
    PadProfile *p=&pad.job.profile;
    pad.view.deadzone=p->deadzone;
    pad.view.layout=p->layout;
    pad.view.pause=p->pause;
    pad.view.rumble=p->rumble && pad.view.capable;
    pad.view.calibrated=pad.job.calibrated;
    memcpy(pad.view.center,pad.job.cal.center,sizeof pad.view.center);
    pad.view.has_custom=p->custom;
}
void PadService_Start(void) {PadStorage_Start();}
void PadService_Get(PadView *out) {
    LOCK();
    *out=pad.view;
    out->waiting=pad.waiting;
    UNLOCK();
}
int PadService_RumbleEnabled(void) {return pad.view.connected && pad.view.rumble;}
int PadService_Threshold(void) {return pad.view.deadzone ? (pad.view.deadzone*32768/100) : 12000;}
int PadService_SwapAB(void) {return 0;} /* layout already resolved before menu/game split */

static int standard_hid(const PsAppInputUsbDeviceInfo *d) {
    /* Common USB adapters. Do not infer a branded layout from VID alone. */
    return PadCatalog_Driver(d->vendor_id,d->product_id)==PAD_HID
           && (active.button_mask&0x3ff)==0x3ff &&
           (active.has_hat || (active.axis_mask&3)==3);
}

int PadService_Attach(const PsAppInputUsbDeviceInfo *d,const char *name,int capable) {
    static const char *const names[]={"Legacy","USB HID","DualShock 4 USB","DualSense USB","Xbox GIP"};
    if(d->protocol_id>PAD_GIP) return 0;
    char id[56];
    snprintf(id,sizeof id,"p%04x_%04x_%04x_%02x_%02x_%08x",
             d->vendor_id,d->product_id,d->device_version,d->interface_number,
             d->protocol_id,(unsigned)d->descriptor_crc);
    LOCK();
    if(d->protocol_id>=PAD_HID && d->protocol_id<=PAD_DUALSENSE) {
        if(!ticket || d->probe_token!=ticket) {UNLOCK(); return 0;}
        active=staging;
    }
    memset(&trace,0,sizeof trace);
    trace.info=*d;
    if(d->protocol_id>=PAD_HID && d->protocol_id<=PAD_DUALSENSE) {
        trace.desc_len=desc_len;
        memcpy(trace.desc,descriptor,desc_len);
    }
    memset(&pad,0,sizeof pad);
    pad.protocol=d->protocol_id;
    pad.synthetic=d->synthetic;
    PadView *v=&pad.view;
    /* Some receivers enumerate first as a management interface. */
    v->connected=!(d->vendor_id==0x2dc8 && d->product_id==0x6013);
    v->capable=(uint8_t)capable;
    v->generation=pad.job.generation=d->device_generation;
    v->crc=d->descriptor_crc;
    v->protocol=d->protocol_id;
    v->interface_number=d->interface_number;
    v->can_calibrate=(pad.protocol!=PAD_HID || (active.axis_mask&3)==3);
    v->vid=d->vendor_id;
    v->pid=d->product_id;
    strcpy(pad.job.id,id);
    if(pad.protocol) name=names[pad.protocol];
    strncpy(v->name,name,sizeof v->name-1);
    pad.defaults.deadzone=37;
    pad.defaults.rumble=v->capable;
    pad.defaults.layout=(pad.protocol==PAD_LEGACY || pad.protocol==PAD_GIP);
    pad.builtin=PadCatalog_Default(id,&pad.defaults);
    if(pad.builtin) v->source=3;
    pad.low_confidence=pad.protocol==PAD_HID && !standard_hid(d);
    pad.job.profile=pad.defaults;
    pad.send=pad.waiting=!pad.synthetic;
    sync_view();
    UNLOCK();
    return 1;
}
int PadService_Detach(void) {
    LOCK();
    int loss=pad.view.connected && !pad.synthetic && pad.view.pause;
    memset(&pad,0,sizeof pad);
    UNLOCK();
    return loss;
}

static void mark_changed(void) {
    sync_view();
    pad.view.needs_setup=pad.view.first_use=0;
    pad.job.revision++;
    pad.send=pad.job.save=pad.view.dirty=!pad.synthetic;
}
static int command(int cmd,int arg) {
    PadView *v=&pad.view;
    PadProfile *p=&pad.job.profile;
    if(!v->connected || pad.waiting) return 0;
    if(v->learning && cmd!=PAD_CANCEL && cmd!=PAD_CONFIRM && cmd!=PAD_SKIP) return 0;
    if(v->calibrating && cmd!=PAD_CAL_CANCEL && cmd!=PAD_RANGE_SAVE) return 0;
    switch(cmd) {
    case PAD_ACCEPT_DEFAULT:
    case PAD_LATER:
        if (!v->first_use || v->generation!=(uint32_t)arg) return 0;
        v->first_use=0;
        if (cmd==PAD_ACCEPT_DEFAULT) mark_changed();
        return 1;
    case PAD_EXPORT_PROFILE:
    case PAD_EXPORT_DIAG: {
        if(exporting || pad.synthetic || v->dirty) return 0;
        PadJob j=pad.job;
        trace.source=v->source;
        snapshot=trace;
        j.trace=&snapshot;
        j.export_kind=cmd==PAD_EXPORT_PROFILE?1:2;
        j.save=0;
        if(!PadStorage_Post(&j)) return 0;
        exporting=1;
        v->export_state=1;
        v->export_kind=j.export_kind;
        return 1;
    }
    case PAD_CENTER:
        if(!pad.have_report || !v->can_calibrate) return 0;
        for(int i=0;i<2;i++) {
            int x=pad.raw.axis[i];
            if(x>8192 || x< -8192) return 0;
            pad.trial.center[i]=pad.trial.lo[i]=pad.trial.hi[i]=(int16_t)x;
        }
        v->range_mask=0;
        v->calibrating=1;
        return 1;
    case PAD_CAL_CANCEL:
        v->calibrating=0;
        return 1;
    case PAD_RANGE_SAVE:
        if(!v->calibrating || !PadCal_Valid(&pad.trial)) return 0;
        for(int i=0;i<2;i++) {
            int delta=pad.raw.axis[i]-pad.trial.center[i];
            if(delta>2048 || delta< -2048) return 0;
        }
        pad.job.cal=pad.trial;
        pad.job.calibrated=1;
        v->calibrating=0;
        break;
    case PAD_CLEAR_CAL:
        pad.job.calibrated=0;
        memset(&pad.job.cal,0,sizeof pad.job.cal);
        break;
    case PAD_LEARN:
        memset(pad.draft,0,sizeof pad.draft);
        v->step=v->needs_setup=v->first_use=0;
        v->learning=1;
        pad.ready=pad.have_report && !pad.raw.buttons && !pad.raw.hat;
        memcpy(pad.neutral,pad.raw.axis,sizeof pad.neutral);
        return 1;
    case PAD_SKIP:
        if(!v->learning||v->step<6||v->step>=10) return 0;
        v->step++;
        return 1;
    case PAD_CANCEL:
        if(!v->learning) return 0;
        v->learning=v->step=0;
        pad.release=1;
        return 1;
    case PAD_CONFIRM:
        if(!v->learning||v->step!=10) return 0;
        memcpy(p->key,pad.draft,10);
        p->custom=1;
        p->layout=2;
        pad.release=1;
        v->learning=v->step=0;
        break;
    case PAD_LAYOUT:
        if(arg<0||arg>2||(arg==2&&!p->custom)) return 0;
        p->layout=(uint8_t)arg;
        break;
    case PAD_RESET:
        *p=pad.defaults;
        pad.job.calibrated=0;
        memset(&pad.job.cal,0,sizeof pad.job.cal);
        break;
    case PAD_DEADZONE:
        if(arg<5||arg>50) return 0;
        p->deadzone=(uint8_t)arg;
        break;
    case PAD_PAUSE: p->pause=(arg!=0); break;
    case PAD_RUMBLE:
        if(!v->capable) return 0;
        p->rumble=(arg!=0);
        break;
    default: return 0;
    }
    mark_changed();
    return 1;
}
int PadService_Command(int cmd,int arg) {
    LOCK();
    int ok=command(cmd,arg);
    UNLOCK();
    return ok;
}

void PadService_Poll(void) {
    PadJob r;
    while(PadStorage_Result(&r)) {
        LOCK();
        if(r.export_kind) {
            exporting=0;
            if(pad.view.connected && r.generation==pad.view.generation && !strcmp(r.id,pad.job.id))
                pad.view.export_state=r.success?2:3;
            UNLOCK();
            continue;
        }
        if(pad.view.connected && r.generation==pad.view.generation &&
           !strcmp(r.id,pad.job.id) && r.revision==pad.job.revision) {
            if(!r.save) {
                if(r.found) {
                    pad.job.profile=r.profile;
                    pad.job.cal=r.cal;
                    pad.job.calibrated=r.calibrated;
                    pad.view.source=r.found;
                }
                pad.waiting=0;
                pad.view.needs_setup=!r.found && !pad.builtin && pad.low_confidence;
                pad.view.saved=(r.found==1);
                pad.view.first_use=!pad.view.saved && !pad.view.needs_setup;
                sync_view();
            } else if(r.success) {
                pad.view.saved=1;
                pad.view.source=1;
                pad.view.dirty=0;
            }
        }
        UNLOCK();
    }
    LOCK();
    int send=pad.send;
    if(send) {r=pad.job; pad.send=0;}
    UNLOCK();
    if(send && !PadStorage_Post(&r)) {
        LOCK();
        if(!r.save) {
            pad.waiting=0;
            pad.view.needs_setup=pad.low_confidence && !pad.builtin;
            pad.view.first_use=!pad.view.needs_setup;
        } else pad.send=1;
        UNLOCK();
    }
}

void PadService_Report(const uint8_t *data,size_t n,int accepted) {
    LOCK();
    if(!accepted) pad.view.rejected=++trace.rejected;
    else {
        pad.view.reports=++trace.reports;
        /* Exclude vendor telemetry and device-specific trailing bytes. */
        if(pad.protocol==PAD_LEGACY && trace.info.interface_class==0xff &&
           trace.info.interface_subclass==0x5d && n==20) n=14;
        else if(pad.protocol!=PAD_HID) n=0;
        unsigned i=trace.next,last=(i+7)%8;
        if(data && n && n<=64 && (!trace.count || trace.length[last]!=n ||
           memcmp(trace.sample[last],data,n))) {
            memcpy(trace.sample[i],data,n);
            trace.length[i]=(uint8_t)n;
            trace.next=(i+1)%8;
            if(trace.count<8) trace.count++;
        }
    }
    UNLOCK();
}

static int pressed(const PadRaw *r,int key) {
    if(key<=0 || key>84) return 0;
    if(key<=64) return (int)((r->buttons>>(key-1))&1);
    if(key<=68) return (r->hat>>(key-65))&1;
    unsigned offset=key-69;
    int v=r->axis[offset/2];
    if(offset<4 && pad.job.calibrated)
        v=PadCal_Map(&pad.job.cal,offset/2,(int16_t)v);
    if(pad.protocol!=PAD_HID && offset>=4 && !(offset&1)) return 0;
    return offset&1 ? v>16384 : v< -16384;
}
static int learn_input(void) {
    int single=0;
    for(int k=1;k<=84;k++) {
        int is_down=pressed(&pad.raw,k);
        if(k>=69) {
            unsigned i=(k-69)/2;
            int delta=(int)pad.raw.axis[i]-pad.neutral[i];
            is_down=((k-69)&1)?delta>20000:delta< -20000;
            if(pad.protocol!=PAD_HID && i>=2 && !((k-69)&1)) is_down=0;
        }
        if(!is_down) continue;
        if(single) return -1;
        single=k;
    }
    return single;
}
static void learn(void) {
    PadView *v=&pad.view;
    int key=learn_input();
    if(!key) {pad.ready=1; pad.release=0; return;}
    if(pad.release || !pad.ready || key<0) return;
    pad.ready=0;
    if(v->step==10) {
        if(key==pad.draft[8]) command(PAD_CONFIRM,0);
        else if(key==pad.draft[9]) command(PAD_CANCEL,0);
        return;
    }
    for(int i=0;i<v->step;i++) if(pad.draft[i]==key) return;
    pad.draft[v->step++]=(uint8_t)key;
}

static int16_t invert(int16_t v) {return v==INT16_MIN?INT16_MAX:(int16_t)-v;}
static void default_hid(PsAppInputPadState *p) {
    /* Normal USB face order for common DirectInput layouts: W S E N.
     * Ambiguous layouts are offered the on-screen wizard. */
    static const uint16_t basic[]={0x4000,0x1000,0x2000,0x8000,0x100,0x200,
                                   0,0,0x20,0x10,0x40,0x80,0x400};
    p->buttons=pad.raw.hat;
    for(unsigned i=0;i<sizeof basic/sizeof *basic;i++)
        if(pad.raw.buttons&(1ULL<<i)) p->buttons|=basic[i];
    p->lx=pad.raw.axis[0];
    p->ly=invert(pad.raw.axis[1]);
    p->rx=pad.raw.axis[3];
    p->ry=invert(pad.raw.axis[4]);
    p->lt=(pad.raw.buttons&64)?255:0;
    p->rt=(pad.raw.buttons&128)?255:0;
}

int PadService_Decode(const PsAppInputUsbDeviceInfo *d,const uint8_t *data,
                      size_t n,PsAppInputPadState *out) {
    if(!data || !n || n>64 || !out || !d ||
       d->device_generation!=pad.view.generation || d->protocol_id!=pad.protocol) return -1;
    if(pad.protocol!=PAD_HID) return PadWire_Decode(pad.protocol,data,n,out);
    int rc=PadHid_Decode(&active,data,n,&pad.raw);
    if(rc==1) {
        memset(out,0,sizeof *out);
        default_hid(out);
    }
    return rc;
}

/* During learning keys are isolated from menu and guest. Raw identities
 * survive changes to the user's selected A/B layout. */
void PadService_Apply(PsAppInputPadState *p) {
    static const uint16_t action[10]={1,2,4,8,0x1000,0x2000,0x100,0x200,16,32};
    LOCK();
    PadView *v=&pad.view;
    if(pad.protocol!=PAD_HID) {
        pad.raw.buttons=p->buttons;
        pad.raw.axis[0]=p->lx;
        pad.raw.axis[1]=invert(p->ly);
        pad.raw.axis[2]=(int16_t)(p->lt*257-32768);
        pad.raw.axis[5]=(int16_t)(p->rt*257-32768);
    }
    if(!pad.have_report) {
        memcpy(pad.neutral,pad.raw.axis,sizeof pad.neutral);
        pad.have_report=1;
    }
    v->connected=1;
    v->lx=p->lx; v->ly=p->ly; v->rx=p->rx; v->ry=p->ry;
    v->lt=p->lt; v->rt=p->rt; v->buttons=p->buttons;
    if(v->calibrating) {
        for(int i=0;i<2;i++) {
            int16_t x=pad.raw.axis[i];
            if(x<pad.trial.lo[i]) pad.trial.lo[i]=x;
            if(x>pad.trial.hi[i]) pad.trial.hi[i]=x;
            if(pad.trial.center[i]-x>=16384) v->range_mask|=1u<<(2*i);
            if(x-pad.trial.center[i]>=16384) v->range_mask|=2u<<(2*i);
        }
        p->lx=p->ly=0;
        p->buttons&=0xfff0;
        UNLOCK();
        return;
    }
    if(v->learning || pad.release) {
        learn();
        memset(p,0,sizeof *p);
        UNLOCK();
        return;
    }
    if(v->layout==2) {
        uint16_t keys=0;
        for(int i=0;i<10;i++)
            if(pressed(&pad.raw,pad.job.profile.key[i])) keys|=action[i];
        /* Preserve access to settings via an unused north button. */
        int north=pad.protocol==PAD_HID ? 4 : (v->vid==0x057e ? 15:16);
        int available=1;
        for(int i=0;i<10;i++) if(pad.job.profile.key[i]==north) available=0;
        if(available && pressed(&pad.raw,north)) keys|=0x8000;
        /* Keep a secondary left stick unless its axes are assigned to
         * custom controls. Never alias learned triggers to system actions. */
        int use_stick=1;
        for(int i=0;i<10;i++) {
            int k=pad.job.profile.key[i];
            if(k>=69 && k<=72) use_stick=0;
        }
        memset(p,0,sizeof *p);
        p->buttons=keys;
        if(!use_stick) {UNLOCK(); return;}
        p->lx=v->lx;p->ly=v->ly;
    } else {
        if(!v->layout && !(v->vid==0x057e && v->pid==0x2009)) {
            uint16_t a=p->buttons&0x1000,b=p->buttons&0x2000;
            p->buttons=(uint16_t)((p->buttons&~0x3000)|(a<<1)|(b>>1));
        }
    }
    if(pad.job.calibrated) {
        p->lx=PadCal_Map(&pad.job.cal,0,pad.raw.axis[0]);
        p->ly=invert(PadCal_Map(&pad.job.cal,1,pad.raw.axis[1]));
    }
    /* Schmitt threshold per direction. The game and UI consume
     * the same conditioned stick, while the test screen sees raw. */
    int16_t *axes[]={&p->lx,&p->ly};
    int high=PadService_Threshold(),low=high*4/5;
    for(int i=0;i<2;i++) {
        int x=*axes[i],mag=x<0?-x:x;
        int direction=x<0?1:2;
        if(mag<(pad.stick[i]==direction ? low:high)) {
            pad.stick[i]=0;
            *axes[i]=0;
        } else {
            pad.stick[i]=(uint8_t)direction;
            if(mag<high) *axes[i]=(int16_t)(x<0?-high:high);
        }
    }
    UNLOCK();
}

void PadService_Dump(void) {
    PadView v;
    PadService_Get(&v);
    char id[56];
    LOCK();
    strcpy(id,pad.job.id);
    UNLOCK();
    PsLog_Printf("[PAD] connected=%u name=%s key=%s gen=%u layout=%u deadzone=%u custom=%u saved=%u dirty=%u learn=%u step=%u setup=%u\r\n",
        v.connected,v.name,id,(unsigned)v.generation,v.layout,v.deadzone,v.has_custom,
        v.saved,v.dirty,v.learning,v.step,v.needs_setup);
    PsLog_Printf("[PAD-DB] source=%u calibrated=%u center=%d,%d calibrating=%u export=%u state=%u reports=%u rejected=%u\r\n",
        v.source,v.calibrated,v.center[0],v.center[1],v.calibrating,v.export_kind,
        v.export_state,(unsigned)v.reports,(unsigned)v.rejected);
}
