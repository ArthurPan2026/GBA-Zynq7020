#include "Gamepad/pad_profile.h"
#include <stdio.h>
#include <string.h>

uint32_t PadProfile_Crc(const uint8_t *data,size_t len) {
    uint32_t crc=~0U;
    for(size_t i=0;i<len;i++) {
        crc^=data[i];
        for(unsigned bit=0;bit<8;bit++) crc=(crc>>1)^((0U-(crc&1U))&0xEDB88320U);
    }
    return ~crc;
}

int PadProfile_Valid(const PadProfile *p) {
    if(p->layout>2 || p->deadzone<5 || p->deadzone>50 || p->pause>1 ||
       p->rumble>1 || p->custom>1 || (p->layout==2 && !p->custom)) return 0;
    for(unsigned i=0;i<10;i++) {
        if(!p->custom && p->key[i]) return 0;
        if(p->key[i]>84 || (p->custom && i<6 && !p->key[i])) return 0;
        if(p->key[i]) for(unsigned j=0;j<i;j++) if(p->key[j]==p->key[i]) return 0;
    }
    return 1;
}

#ifndef PAD_HOST_TEST
#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"
#include "Storage/Inc/ps_fatfs_storage.h"
#include "ps_log.h"

#define PAD_DIR "0:/GBA/controllers"
#define USER_DIR PAD_DIR "/user"
static QueueHandle_t jobs,results;
static char record[512],database[16385];

static int read_text(const char *path,char *buf,unsigned cap) {
    PsFatFsStorageReadResult r={0};
    if(PsFatFsStorage_ReadFileToMemory(path,(UINTPTR)buf,cap-1,&r)!=XST_SUCCESS ||
       !r.bytes_loaded || r.bytes_loaded>=cap || memchr(buf,0,r.bytes_loaded)) return 0;
    buf[r.bytes_loaded]=0;
    return 1;
}

/* Each database row is a TOML bare key and a fixed-width integer array.
 * The bounded decimal reader never walks into the next record. */
static int number(const char **s,uint32_t *n) {
    const char *p=*s;
    while(*p==' '||*p=='\t') p++;
    if(*p<'0'||*p>'9') return 0;
    uint32_t v=0;
    do {
        unsigned digit=*p++-'0';
        if(v>(UINT32_MAX-digit)/10U) return 0;
        v=v*10U+digit;
    } while(*p>='0' && *p<='9');
    while(*p==' '||*p=='\t') p++;
    *n=v;
    *s=p;
    return 1;
}
static int row(const char *s,const char *id,PadProfile *out) {
    size_t n=strlen(id);
    if(strncmp(s,id,n)) return 0;
    s+=n;
    while(*s==' '||*s=='\t') s++;
    if(*s++!='=') return 0;
    while(*s==' '||*s=='\t') s++;
    if(*s++!='[') return 0;
    uint8_t v[15];
    for(unsigned i=0;i<15;i++) {
        uint32_t x;
        if(!number(&s,&x)||x>255||*s++!=(i==14?']':',')) return 0;
        v[i]=(uint8_t)x;
    }
    while(*s==' '||*s=='\t'||*s=='\r') s++;
    if(*s && *s!='\n' && *s!='#') return 0;
    PadProfile p={v[0],v[1],v[2],v[3],v[4],{0}};
    memcpy(p.key,v+5,10);
    if(!PadProfile_Valid(&p)) return 0;
    *out=p;
    return 1;
}

static int read_slot(const char *id,unsigned slot,uint32_t *seq,PadProfile *p,PadCalibration *cal) {
    memset(cal,0,sizeof *cal);
    char path[112];
    snprintf(path,sizeof path,USER_DIR "/%s_%u.toml",id,slot);
    if(!read_text(path,record,sizeof record)) return 0;
    const char *s=record;
    if(strncmp(s,"sequence = ",11)) return 0;
    s+=11;
    if(!number(&s,seq)||*s++!='\n'||!row(s,id,p)) return 0;
    const char *end=strchr(s,'\n');
    if(!end) return 0;
    if(!strncmp(end+1,"stick = [",9)) {
        s=end+10;
        int16_t *pairs[]={cal->center,cal->lo,cal->hi};
        for(unsigned i=0;i<6;i++) {
            uint32_t x;
            if(!number(&s,&x)||x>65535||*s++!=(i==5?']':',')) return 0;
            pairs[i/2][i%2]=(int16_t)((int)x-32768);
        }
        if(*s!='\n'||!PadCal_Valid(cal)) return 0;
        end=s;
    }
    if(strncmp(end+1,"crc = ",6)) return 0;
    s=end+7;
    uint32_t crc;
    return number(&s,&crc) && !strcmp(s,"\n") &&
           crc==PadProfile_Crc((const uint8_t*)record,(size_t)(end+1-record));
}

static int format_profile(const PadJob *j,char *out,size_t cap) {
    const PadProfile *p=&j->profile;
    const uint8_t *k=p->key;
    return snprintf(out,cap,"%s = [%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u]\n",
        j->id,p->layout,p->deadzone,p->pause,p->rumble,p->custom,
        k[0],k[1],k[2],k[3],k[4],k[5],k[6],k[7],k[8],k[9]);
}

static int write_slot(const PadJob *j,unsigned slot,uint32_t seq) {
    char path[112];
    const PadProfile *p=&j->profile;
    if(!PadProfile_Valid(p) || PsFatFsStorage_EnsureDirectory("0:/GBA")!=XST_SUCCESS ||
       PsFatFsStorage_EnsureDirectory(PAD_DIR)!=XST_SUCCESS ||
       PsFatFsStorage_EnsureDirectory(USER_DIR)!=XST_SUCCESS) return 0;
    snprintf(path,sizeof path,USER_DIR "/%s_%u.toml",j->id,slot);
    int n=snprintf(record,sizeof record,"sequence = %u\n",(unsigned)seq);
    n+=format_profile(j,record+n,sizeof record-n);
    if(j->calibrated) {
        const PadCalibration *c=&j->cal;
        if(!PadCal_Valid(c)) return 0;
        n+=snprintf(record+n,sizeof record-n,"stick = [%d,%d,%d,%d,%d,%d]\n",
            32768+c->center[0],32768+c->center[1],32768+c->lo[0],32768+c->lo[1],
            32768+c->hi[0],32768+c->hi[1]);
    }
    if(n<1 || (size_t)n>sizeof record-32) return 0;
    uint32_t crc=PadProfile_Crc((const uint8_t*)record,n);
    n+=snprintf(record+n,sizeof record-n,"crc = %u\n",(unsigned)crc);
    PsFatFsStorageWriteResult r={0};
    uint32_t check;
    PadProfile copy;
    PadCalibration check_cal;
    return PsFatFsStorage_WriteMemoryToFile(path,(UINTPTR)record,n,&r)==XST_SUCCESS &&
           r.bytes_written==(u32)n && read_slot(j->id,slot,&check,&copy,&check_cal) &&
           (!j->calibrated || !memcmp(&j->cal,&check_cal,sizeof check_cal)) &&
           check==seq && !memcmp(p,&copy,sizeof copy);
}

static size_t put_hex(char *dest,const uint8_t *data,unsigned n) {
    static const char hex[]="0123456789abcdef";
    for(unsigned i=0;i<n;i++) {
        dest[2*i]=hex[data[i]>>4];
        dest[2*i+1]=hex[data[i]&15];
    }
    return 2*n;
}

/* Explicit exports only. File identities come from the numeric USB key.
 * Never write over either slot or the shared mapping table. */
static int export_snapshot(const PadJob *j) {
    char path[120];
    const PadTrace *t=j->trace;
    if(!PadProfile_Valid(&j->profile) || !t || t->desc_len>2048 || t->count>8 ||
       PsFatFsStorage_EnsureDirectory("0:/GBA")!=XST_SUCCESS ||
       PsFatFsStorage_EnsureDirectory(PAD_DIR)!=XST_SUCCESS ||
       PsFatFsStorage_EnsureDirectory(PAD_DIR "/export")!=XST_SUCCESS) return 0;
    snprintf(path,sizeof path,PAD_DIR "/export/%s_%s.toml",j->id,j->export_kind==1?"profile":"diag");
    int n=format_profile(j,database,sizeof database);
    if(n<=0 || n>256) return 0;
    if(j->export_kind==2) {
        const PsAppInputUsbDeviceInfo *d=&t->info;
        n+=snprintf(database+n,sizeof database-n,
            "schema = 1\nsource = %u\nreports = %u\nrejected = %u\n"
            "interface = [%u,%u,%u,%u,%u,%u,%u,%u]\ndescriptor = \"",
            t->source,(unsigned)t->reports,(unsigned)t->rejected,
            d->interface_class,d->interface_subclass,d->interface_protocol,
            d->ep_in_addr,d->ep_out_addr,d->ep_in_mps,d->ep_in_interval_ms,d->ep_out_interval_ms);
        n+=(int)put_hex(database+n,t->desc,t->desc_len);
        n+=snprintf(database+n,sizeof database-n,"\"\nsamples = [");
        for(unsigned i=0;i<t->count;i++) {
            unsigned k=(t->next+8-t->count+i)%8;
            if(t->length[k]>64) return 0;
            if(i) database[n++]=',';
            database[n++]='"';
            n+=(int)put_hex(database+n,t->sample[k],t->length[k]);
            database[n++]='"';
        }
        database[n++]=']';
        database[n++]='\n';
    }
    uint32_t crc=PadProfile_Crc((const uint8_t*)database,n);
    PsFatFsStorageWriteResult r={0};
    if(PsFatFsStorage_WriteMemoryToFile(path,(UINTPTR)database,n,&r)!=XST_SUCCESS ||
       r.bytes_written!=(u32)n || !read_text(path,database,sizeof database) ||
       strlen(database)!=(size_t)n || PadProfile_Crc((const uint8_t*)database,n)!=crc) return 0;
    return 1;
}

static void process(PadJob *j) {
    if(j->export_kind) {
        j->success=export_snapshot(j);
        return;
    }
    uint32_t a=0,b=0;
    PadProfile first={0},second={0};
    PadCalibration ca,cb;
    int va=read_slot(j->id,0,&a,&first,&ca),vb=read_slot(j->id,1,&b,&second,&cb);
    unsigned use_b=vb && (!va || (int32_t)(b-a)>0);
    j->found=0;
    if(j->save) {
        j->success=write_slot(j,!use_b,(use_b?b:(va?a:0))+1U);
        return;
    }
    j->success=1;
    if(va||vb) {
        j->profile=use_b?second:first;
        j->cal=use_b?cb:ca;
        j->calibrated=PadCal_Valid(&j->cal);
        j->found=1;
    } else if(read_text(PAD_DIR "/mappings.toml",database,sizeof database)) {
        const char *s=database;
        while(s && *s) {
            while(*s==' '||*s=='\t') s++;
            if(!strncmp(s,j->id,strlen(j->id))) {
                if(j->found || !row(s,j->id,&j->profile)) {j->found=0; break;}
                j->found=2;
            }
            s=strchr(s,'\n');
            if(s) s++;
        }
    }
}

/* A single worker serializes slot selection, write and readback. FatFs
 * requests still use the project's storage owner. Never block USB or UI. */
static void worker(void *unused) {
    (void)unused;
    PadJob j;
    for(;;) if(xQueueReceive(jobs,&j,portMAX_DELAY)==pdTRUE) {
        process(&j);
        if(j.save && !j.success)
            PsLog_Event("input",PS_LOG_WARN,"[PAD] profile save failed %s\r\n",j.id);
        (void)xQueueSend(results,&j,portMAX_DELAY);
    }
}
void PadStorage_Start(void) {
    if(jobs) return;
    jobs=xQueueCreate(6,sizeof(PadJob));
    results=xQueueCreate(6,sizeof(PadJob));
    if(!jobs||!results||xTaskCreate(worker,"padcfg",1536,NULL,tskIDLE_PRIORITY+1,NULL)!=pdPASS) {
        if(jobs) vQueueDelete(jobs);
        if(results) vQueueDelete(results);
        jobs=results=NULL;
        PsLog_Event("input",PS_LOG_WARN,"[PAD] configuration storage unavailable\r\n");
    }
}
int PadStorage_Post(const PadJob *j) {return jobs && xQueueSend(jobs,j,0)==pdTRUE;}
int PadStorage_Result(PadJob *j) {return results && xQueueReceive(results,j,0)==pdTRUE;}
#endif
