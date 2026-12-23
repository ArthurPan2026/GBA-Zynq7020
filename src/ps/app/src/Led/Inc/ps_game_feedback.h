#pragma once
#include <stdint.h>

/* Shared XRGB8888 raster for the game back buffer and LVGL header. */
enum { HUD_WIDTH=80, HUD_HEIGHT=14 };
void PsHud_Exit(unsigned progress);
void PsHud_Game(uint32_t *frame,unsigned stride_bytes);

/* Five-row pixel labels for the native 240-wide game canvas. */
static inline void PsHud_Target(uint32_t *dst,unsigned stride,unsigned hdmi,unsigned alpha) {
    static const unsigned char rows[2][5][4]={
        {{0,5,6,0},{0,5,5,0},{0,7,6,0},{0,5,4,0},{0,5,4,0}},
        {{5,6,17,7},{5,5,27,2},{7,5,21,2},{5,5,17,2},{5,6,17,7}}
    };
    for(unsigned y=0;y<14;y++) for(unsigned x=0;x<20;x++) {
        unsigned color=(!x || !y || y==13) ? 0x314d3a : 0x14221b;
        if(y>=4 && y<9) {
            for(unsigned k=0;k<4;k++) {
                unsigned w=k==2 && hdmi ? 5 : 3;
                unsigned begin=2+k*4+(k==3 && hdmi ? 2 : 0);
                if(x>=begin && x<begin+w &&
                   (rows[!!hdmi][y-4][k] & (1U<<(begin+w-1-x)))) color=0xf2f7e8;
            }
        }
        uint32_t old=dst[y*stride+x];
        unsigned rb=0xff00ff,g=0xff00;
        dst[y*stride+x]=((((color&rb)*alpha+(old&rb)*(16-alpha))>>4)&rb) |
                        ((((color&g)*alpha+(old&g)*(16-alpha))>>4)&g);
    }
}

static inline void PsHud_Paint(uint32_t *dst,unsigned stride,unsigned level,
                               unsigned returning,unsigned alpha) {
    if(!alpha || stride<HUD_WIDTH || !dst) return;
    if(level>100) level=100;
    if(alpha>16) alpha=16;
    static const uint8_t icons[][8]={
        {16,50,241,245,245,241,50,16}, {16,48,240,240,240,240,48,16},
        {32,64,254,65,33,1,1,126}, {254,171,171,131,189,165,165,255}
    };
    static const uint16_t glyphs[]={
        075557,026227,071747,071717,055711,074717,074757,071111,075757,075717
    };
    const unsigned color=returning?0xf0b84d:0x70d95e;
    const unsigned white=0xf2f7e8;
    const unsigned segments=(level+4)/5;
    for(unsigned y=0;y<HUD_HEIGHT;y++) {
        for(unsigned x=0;x<HUD_WIDTH;x++) {
            unsigned c=0x14221b;
            if(!x || !y || x==79 || y==13) c=0x314d3a;
            else if(x>=3 && x<11 && y>=3 && y<11) {
                unsigned icon = returning ? (level == 100 ? 3 : 2) : (level ? 0 : 1);
                if(icons[icon][y-3]&(128u>>(x-3))) c=returning?color:white;
                if(!level && !returning && x>=8 && (y==x-3 || y==15-x)) c=0xe05a4f;
            } else if(x>=14 && x<54 && y>=4 && y<=9) {
                if(!(x&1)) c=(x-14)/2<segments?color:0x314d3a;
            } else if(x>=57 && x<69 && y>=4 && y<9) {
                unsigned i=(x-57)/4,j=(x-57)%4;
                unsigned div=i==0?100:i==1?10:1;
                if(j<3 && (level>=div || div==1) &&
                   ((glyphs[level/div%10]>>((8-y)*3+2-j))&1)) c=white;
            } else if(x>=70 && x<=74 && y>=4 && y<9) {
                if(x+y==78 || (x==70 && y==4) || (x==74 && y==8)) c=white;
            }
            uint32_t *pixel=&dst[y*stride+x];
            if(alpha==16) *pixel=c;
            else {
                unsigned rb=0xff00ff, g=0xff00;
                *pixel=((((c&rb)*alpha+(*pixel&rb)*(16-alpha))>>4)&rb) |
                       ((((c&g)*alpha+(*pixel&g)*(16-alpha))>>4)&g);
            }
        }
    }
}
