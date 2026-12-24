// A disc's own menu as one endless programme. Navigation, button planes and input are the headset's own code
// (disc_shared.h, taken out of ffmpeg_dvd_nav.c and ffmpeg_bd_mvc.c). There a demuxer inside FFmpeg sits on top
// of it; here the bytes of the disc are handed on with their time stamps moved onto one rising timeline.
#include "disc_shared.h"

#define MENU_BASE 90000        // the first picture is a second in, so no stamp falls below zero
#define MENU_UNIT (512*1024)   // about 100 ms of a Blu-ray menu

static struct {uint8_t *data;size_t size,room;} unit;
static int put(const void *data,size_t n){
    if(unit.size+n>unit.room){
        size_t room=(unit.size+n)*2;
        uint8_t *grown=realloc(unit.data,room);
        if(!grown)return 0;
        unit.data=grown;unit.room=room;
    }
    memcpy(unit.data+unit.size,data,n);unit.size+=n;
    return 1;
}
static int64_t stamp(const uint8_t *p){
    return (int64_t)(p[0]>>1&7)<<30 | (int64_t)p[1]<<22 | (int64_t)(p[2]>>1)<<15 | p[3]<<7 | p[4]>>1;
}
static void set_stamp(uint8_t *p,int64_t v){
    p[0]=(p[0]&0xf1) | (uint8_t)(v>>29&0x0e);p[1]=(uint8_t)(v>>22);p[2]=(uint8_t)(v>>14)|1;p[3]=(uint8_t)(v>>7);p[4]=(uint8_t)(v<<1)|1;
}
// Both stamps of a PES header, or NULL for what is absent. [p] is at 00 00 01 id.
static int stamps(uint8_t *p,int n,uint8_t **pts,uint8_t **dts){
    *pts=*dts=NULL;
    if(n<9 || (p[6]&0xc0)!=0x80)return 0;
    if((p[7]&0x80) && p[8]>=5 && n>=14)*pts=p+9;
    if((p[7]&0xc0)==0xc0 && p[8]>=10 && n>=19)*dts=p+14;
    return *pts!=NULL;
}

/* ---- DVD ---- */
static uint8_t *vobu,*still;
static size_t vobu_size,still_size;
static int vobu_open;
static uint8_t spu_data[65536];
static int spu_size;

// Walks the PES packets of one 2048 byte pack.
#define EACH_PES(pack,at,id,len) for(int at=14+((pack)[13]&7),id=0,len=0; \
    at+6<=2048 && !(pack)[at] && !(pack)[at+1] && (pack)[at+2]==1 && ((id=(pack)[at+3]),(len=6+((pack)[at+4]<<8|(pack)[at+5])),at+len<=2048); at+=len)

static void dvd_pack(ThruDvd *d,const uint8_t *pack){
    if(vobu_size+2048>8*1024*1024)return;
    EACH_PES(pack,at,id,len){
        if(id!=0xbd || len<10)continue;
        const int body=at+9+pack[at+8],end=at+len;
        if(body>=end || (pack[body]&0xe0)!=0x20)continue;
        // Button pictures. The player gets them as the menu's plane, never as subtitles.
        const int n=end-body-1;
        if((pack[body]&31)==d->spu_stream && spu_size+n<=(int)sizeof(spu_data)){
            memcpy(spu_data+spu_size,pack+body+1,n);spu_size+=n;
            if(spu_size>=2){
                const int whole=spu_data[0]<<8|spu_data[1];
                if(spu_size>=whole){
                    if(whole>=4 && spu_decode(d,spu_data,whole)>=0)menu_publish(d);
                    spu_size=0;
                }
            }
        }
        return;
    }
    memcpy(vobu+vobu_size,pack,2048);vobu_size+=2048;
}

// A VOBU whose only picture is the menu's background: without an end code after it a decoder keeps it back
// until the next picture, which may never come. The same mark as finish_menu_video() of the headset.
static int one_picture(void){
    static uint8_t bytes[4*1024*1024];
    static uint32_t from[4*1024*1024];
    uint32_t n=0;
    for(size_t p=0;p<vobu_size;p+=2048)EACH_PES(vobu+p,at,id,len){
        if(id!=0xe0 || len<9)continue;
        for(int i=at+9+vobu[p+at+8];i<at+len && n<sizeof(bytes);i++){from[n]=(uint32_t)p+i;bytes[n++]=vobu[p+i];}
    }
    int pictures=0,sequence=0,intra=0;
    for(uint32_t i=0;i+8<n;i++){
        if(bytes[i] || bytes[i+1] || bytes[i+2]!=1)continue;
        if(bytes[i+3]==0xb3)sequence=1;
        if(!bytes[i+3]){pictures++;intra=((bytes[i+5]>>3)&7)==1;}
    }
    if(pictures==1 && sequence && intra)for(uint32_t i=0;i+10<=n;i++)
        if(!bytes[i] && !bytes[i+1] && bytes[i+2]==1 && bytes[i+3]==0xb5 && bytes[i+4]>>4==1)vobu[from[i+9]]|=0x80; // low_delay
    return n ? (pictures==1 && sequence && intra ? 1 : 2) : 0;
}
static int finish_picture(const uint8_t *pack){
    static const uint8_t end[]={0,0,1,0xe0,0,7,0x80,0,0,0,0,1,0xb7};
    uint8_t head[14];
    memcpy(head,pack,14);head[13]&=0xf8;
    return put(head,14) && put(end,sizeof(end));
}
static int dvd_unit(ThruDvd *d){
    if(!vobu_open && !vobu_size)return 1;
    const int pictures=one_picture();
    uint8_t *pts,*dts;
    if(!pictures && still_size){
        // A still background under sound: show it again, or the picture is over before the sound is.
        for(size_t p=0;p<still_size;p+=2048)EACH_PES(still+p,at,id,len)if(stamps(still+p+at,len,&pts,&dts)){
            set_stamp(pts,d->packet_time);if(dts)set_stamp(dts,d->packet_time);
        }
        if(!put(still,still_size) || !finish_picture(still))return 0;
    }
    if(pictures)still_size=0;
    for(size_t p=0;p<vobu_size;p+=2048){
        int shown=0;
        EACH_PES(vobu+p,at,id,len){
            if(id!=0xe0 && id!=0xbd && (id&0xe0)!=0xc0)continue;
            shown|=id==0xe0;
            if(stamps(vobu+p+at,len,&pts,&dts)){
                set_stamp(pts,stamp(pts)+d->packet_offset);if(dts)set_stamp(dts,stamp(dts)+d->packet_offset);
            }
        }
        if(pictures==1 && shown && still_size+2048<=4*1024*1024){memcpy(still+still_size,vobu+p,2048);still_size+=2048;}
    }
    if(!put(vobu,vobu_size) || (pictures==1 && !finish_picture(vobu)))return 0;
    vobu_size=0;vobu_open=0;spu_size=0;
    return 1;
}
static int dvd_menu_open(ThruDvd *d){
    if(!d->has_menu || !(vobu=malloc(8*1024*1024+2048)) || !(still=malloc(4*1024*1024+2048)) || !(d->plane=calloc(DVD_PLANE,4)))return 0;
    static AVFormatContext outer;
    d->outer=&outer;d->menu=1;d->audio_index=d->subtitle_index=-1;
    d->epoch_end=MENU_BASE;
    dvdnav_set_readahead_flag(d->nav,0);dvdnav_set_PGC_positioning_flag(d->nav,1);
    dvdnav_title_play(d->nav,d->titles[d->selected].number);
    if(call_menu(d)!=DVDNAV_STATUS_OK)return 0;
    uint32_t w=0,h=0;
    dvdnav_get_video_resolution(d->nav,&w,&h);
    d->width=720;d->height=480;
    if(w>0 && w<=720 && h>0 && h<=576){d->width=w;d->height=h;}
    dvd_menu=d;d->version=++dvd_version;
    return 1;
}
// 0 the menu ended, 1 it goes on, 2 it waits for the viewer.
static int dvd_menu_step(ThruDvd *d){
    uint8_t pack[2048];
    menu_deadline();
    for(;;){
        const int n=menu_read(d,pack,2048);
        if(n==2048){vobu_open=1;dvd_pack(d,pack);continue;}
        if(n==AVERROR_EOF && d->reset){
            d->reset=0;
            if(!dvd_unit(d))return 0;
            d->packet_offset=d->epoch_offset;
            d->packet_time=d->last_end+d->epoch_offset;
            if(d->pci.pci_gi.vobu_e_ptm==(uint32_t)d->last_end)d->packet_time=d->pci.pci_gi.vobu_s_ptm+d->epoch_offset;
            d->packet_end=d->epoch_end;
            vobu_open=1;
            return 1;
        }
        if(n==AVERROR_EXIT){
            if(!d->still_until && !(d->seen && dvdnav_is_domain_vts(d->nav)))return 1; // the disc is slow
            return dvd_unit(d)?2:0;
        }
        dvd_unit(d);
        return 0;
    }
}

/* ---- Blu-ray ---- */
static struct {int64_t last;unsigned epoch;} streams[8192];
static int64_t bd_offset,bd_end=MENU_BASE,bd_epoch_raw;
static unsigned bd_epoch;
// Menus loop clips and jump between playlists: one rising timeline, as in menu_packet() of the headset.
static int bd_packet(uint8_t *p){
    if(p[4]!=0x47)return 1;
    const int pid=(p[5]&31)<<8|p[6];
    if((pid&~31)==0x1200 || (pid&~31)==0x1400)return 1; // subtitles and button pictures
    int at=8+((p[7]&0x20)?1+p[8]:0);
    if((p[5]&0x40) && (p[7]&0x10) && at+9<=192 && !p[at] && !p[at+1] && p[at+2]==1 && pid>=0x1000){
        uint8_t *pts,*dts;
        if(stamps(p+at,192-at,&pts,&dts)){
            const int64_t raw=stamp(dts?dts:pts),last=streams[pid].last;
            if(last<0 || raw<last-45000 || raw>last+900000){
                if(bd_epoch && streams[pid].epoch<bd_epoch && llabs(raw-bd_epoch_raw)<900000)streams[pid].epoch=bd_epoch;
                else {bd_offset=bd_end+3754-raw;bd_epoch_raw=raw;streams[pid].epoch=++bd_epoch;}
            }
            streams[pid].last=raw;
            set_stamp(pts,stamp(pts)+bd_offset);if(dts)set_stamp(dts,stamp(dts)+bd_offset);
            bd_end=FFMAX(bd_end,raw+bd_offset);
        }
    }
    return put(p,192);
}
static BdMvc bd_session;
static int bd_menu_open(BLURAY *bd){
    static AVFormatContext outer;
    for(int i=0;i<8192;i++)streams[i].last=-1;
    memset(&menu_shared,0,sizeof(menu_shared));
    bd_session.outer=&outer;bd_session.disc=bd;
    menu_shared.owner=&bd_session;menu_shared.title=menu_shared.playlist=-1;
    menu_shared.audio_index=menu_shared.pg_index=-1;
    bd_session.menu_probe_started=av_gettime_relative();
    bd_register_overlay_proc(bd,&bd_session,menu_overlay);
    return bd_play(bd);
}
static int bd_menu_step(void){
    static uint8_t data[6144*8+192];
    static int kept;
    menu_deadline();
    for(;;){
        const int n=bd_menu_read(&bd_session,data+kept,6144*8);
        if(n==AVERROR_EXIT)return bd_session.still_until?2:1;
        if(n<=0)return 0;
        kept+=n;
        int at=0;
        for(;at+192<=kept;at+=192)if(!bd_packet(data+at))return 0;
        memmove(data,data+at,kept-=at);
        if(unit.size>=MENU_UNIT)return 1;
    }
}

/* ---- The player's questions: 0 what comes next, 1 where the menu is, 2 its button picture, 3 the viewer's hand. ---- */
static int serve_menu(ThruDvd *d){
    static char text[1024];
    static uint8_t *plane;
    int64_t ask;
    int32_t arg;
    if(!(plane=malloc(24+1920*1080*4)))return 5;
    while(transfer(0,&ask,8) && transfer(0,&arg,4)){
        if(ask==0){
            unit.size=0;
            int64_t zero[2]={0};
            if(!put(zero,16))return 5;
            const int state=d?dvd_menu_step(d):bd_menu_step();
            ((int64_t*)unit.data)[0]=state;
            ((int64_t*)unit.data)[1]=((d?(vobu_open?d->packet_time:d->epoch_end):bd_end)-MENU_BASE)/90;
            if(!reply(unit.data,(uint32_t)unit.size))break;
        }else if(ask==1){
            const int n=avformat_thru3d_bd_menu_state(text,sizeof(text));
            if(n<=0 || !reply(text,n))break;
        }else if(ask==2){
            int32_t rect[6]={0};
            const int n=avformat_thru3d_bd_menu_overlay(arg,plane+24,1920*1080*4,rect);
            memcpy(plane,rect,24);
            if(!reply(plane,24+(n>0?n:0)))break;
        }else if(ask==3){
            int32_t done=avformat_thru3d_bd_menu_input(arg>>26,arg>>13&8191,arg&8191);
            if(!reply(&done,4))break;
        }else break;
    }
    return 0;
}
