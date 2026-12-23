// Plain DVD-Video input. libdvdread owns the filesystem/ISO and sector mapping.
// Titles come from the same selection routine as the Android FFmpeg extension.
// One unprivileged, single-disc child per open. No shell or network protocol.
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <io.h>
#include <ctype.h>
#include <string.h>
#include <fcntl.h>
#include <dvdread/ifo_read.h>
#include <dvdnav/dvdnav.h>
#include "scan.h"
#include <libbluray/bluray.h>

typedef struct {uint32_t first,count;} Segment;
typedef struct {Segment spans[255];int count,pgcn;int64_t blocks;} Range;
static int layout(ThruDvd *d,DvdTitle *t,Range *r) {
    title_info_t *entry=&d->vmg->tt_srpt->title[t->number-1];
    if(t->angles!=1 || !entry->vts_ttn) return 0;
    ifo_handle_t *v=ifoOpen(d->reader,t->vts);
    int ok=0;
    if(!v) return 0;
    if(!v->vts_ptt_srpt || !v->vts_pgcit || entry->vts_ttn>v->vts_ptt_srpt->nr_of_srpts)goto done;
    ttu_t *unit=&v->vts_ptt_srpt->title[entry->vts_ttn-1];
    if(!unit->ptt || !unit->nr_of_ptts || unit->nr_of_ptts!=t->chapters)goto done;
    int number=unit->ptt[0].pgcn;
    if(!number || number>v->vts_pgcit->nr_of_pgci_srp)goto done;
    pgc_t *pg=v->vts_pgcit->pgci_srp[number-1].pgc;
    if(!pg || !pg->program_map || !pg->cell_playback || !pg->nr_of_cells ||
       pg->nr_of_programs!=unit->nr_of_ptts || pg->program_map[0]!=1)goto done;
    for(int i=0;i<t->chapters;i++)if(unit->ptt[i].pgcn!=number || unit->ptt[i].pgn!=i+1)goto done;
    for(int i=0;i<pg->nr_of_cells;i++){
        cell_playback_t *cell=pg->cell_playback+i;
        if(cell->block_type || cell->last_sector<cell->first_sector || cell->last_sector>=8388608)goto done;
        uint32_t n=cell->last_sector+1-cell->first_sector;
        r->spans[r->count++]=(Segment){cell->first_sector,n};
        r->blocks+=n;
        if(r->blocks>8388608)goto done;
    }
    r->pgcn=number;
    ok=r->blocks>0;
done:
    ifoClose(v);return ok;
}

static dvd_file_t *open_title(ThruDvd *d,DvdTitle *t,Range *r){
    if(!layout(d,t,r))return NULL;
    dvd_file_t *file=DVDOpenFile(d->reader,t->vts,DVD_READ_TITLE_VOBS);
    if(!file)return NULL;
    int64_t blocks=DVDFileSize(file);
    for(int i=0;i<r->count;i++){
        if((int64_t)r->spans[i].first+r->spans[i].count>blocks){
            DVDCloseFile(file);
            return NULL;
        }
    }
    return file;
}

static int fetch(dvd_file_t *file,const Range *r,int64_t offset,uint8_t *buf,int count){
    if(offset<0 || count<1 || count>131072 || offset>r->blocks*2048-count)return 0;
    int64_t block=offset/2048;
    int shift=offset%2048, left=(shift+count+2047)/2048, used=0;
    for(int i=0;i<r->count && left;i++){
        Segment s=r->spans[i];
        if(block>=s.count){block-=s.count;continue;}
        int n=(int)(s.count-block);
        if(n>left)n=left;
        if(DVDReadBlocks(file,(int)(s.first+block),n,buf+used*2048)!=n)return 0;
        block=0;used+=n;left-=n;
    }
    return !left;
}

static HANDLE input,output;
static int transfer(int send,void *buf,DWORD n){
    DWORD step;
    while(n){
        BOOL ok=send ? WriteFile(output,buf,n,&step,NULL) : ReadFile(input,buf,n,&step,NULL);
        if(!ok || !step)return 0;
        n-=step;buf=(char*)buf+step;
    }
    return 1;
}
static int reply(void *buf,uint32_t length){
    return transfer(1,&length,4) && transfer(1,buf,length);
}
// bd_seek() lands at an access point. Serve byte-exact ranges to the shared
// loopback demuxer, including unaligned reads in the middle of a transport packet.
static int read_bd(BLURAY *bd,int64_t offset,uint8_t *buf,int len){
    if(bd_tell(bd)!=(uint64_t)offset && bd_seek(bd,offset)<0)return 0;
    int64_t delta=offset-(int64_t)bd_tell(bd);
    if(delta<0)return 0;
    while(delta>0){
        int n=bd_read(bd,buf,delta>131072?131072:(int)delta);
        if(n<=0)return 0;
        delta-=n;
    }
    while(len>0){
        int n=bd_read(bd,buf,len);
        if(n<=0)return 0;
        buf+=n;len-=n;
    }
    return 1;
}

static int stream_bd(BLURAY *bd,int request){
    const BLURAY_DISC_INFO *info=bd_get_disc_info(bd);
    if(!info || !info->bluray_detected)return -1;
    if(info->aacs_detected || info->bdplus_detected)return 2;
    uint32_t count=bd_get_titles(bd,TITLES_RELEVANT,0);
    int selected=-1,playlist=-1,at=0,clips=0;
    uint64_t duration=0;
    static char titles[250*1024],meta[256*1024];
    for(uint32_t i=0;i<count;i++){
        BLURAY_TITLE_INFO *t=bd_get_title_info(bd,i,0);
        if(!t)continue;
        if(t->duration && t->clip_count){
            if((request<0 && t->duration>duration) || (request>=0 && t->playlist==(uint32_t)request)){
                selected=i;playlist=t->playlist;duration=t->duration;clips=t->clip_count;
            }
            int n=snprintf(titles+at,sizeof(titles)-at,
                "%s{\"playlist\":%u,\"duration_ms\":%llu,\"chapters\":%u,\"audio\":%u,\"subtitles\":%u}",
                at?",":"",t->playlist,(unsigned long long)t->duration/90,t->chapter_count,
                (unsigned)t->clips[0].audio_stream_count,(unsigned)t->clips[0].pg_stream_count);
            if(n<=0 || n>=sizeof(titles)-at){bd_free_title_info(t);return 4;}
            at+=n;
        }
        bd_free_title_info(t);
    }
    if(selected<0)return 3;
    // An unpacked 3D disc can hold its films only as interleaved pairs, with empty files for one eye.
    // Nothing is served from those here: the player reads the disc as one image.
    int64_t size=bd_select_title(bd,selected) ? (int64_t)bd_get_title_size(bd) : 0;
    if(size<=0 && !info->content_exist_3D)return 3;
    int n=snprintf(meta,sizeof(meta),"{\"menu\":\"unsupported\",\"bluray\":true,\"stereo\":%s,\"clips\":%d,\"size\":%lld,\"playlist\":%d,"
        "\"titles\":[%s],\"interval\":0,\"addresses\":[0]}",info->content_exist_3D?"true":"false",clips,size,playlist,titles);
    if(size<0 || n<=0 || n>=sizeof(meta) || !reply(meta,n))return 5;
    static uint8_t data[131072];
    int64_t offset;
    int32_t len;
    while(transfer(0,&offset,8) && transfer(0,&len,4)){
        if(offset<0 || len<1 || len>sizeof(data) || offset>size-len ||
            !read_bd(bd,offset,data,len) || !reply(data,len))break;
    }
    return 0;
}

int main(void){
    SetErrorMode(SEM_FAILCRITICALERRORS|SEM_NOGPFAULTERRORBOX);
    SetDllDirectoryW(L"");
    input=GetStdHandle(STD_INPUT_HANDLE);
    if(!DuplicateHandle(GetCurrentProcess(),GetStdHandle(STD_OUTPUT_HANDLE),GetCurrentProcess(),
                         &output,0,FALSE,DUPLICATE_SAME_ACCESS))return 1;
    if(!freopen("NUL","w",stdout) || !freopen("NUL","w",stderr))return 1;
    int32_t len=0,request=0;
    char path[2048];
    if(!transfer(0,&len,4) || len<3 || len>=sizeof(path) || !transfer(0,&request,4) ||
       !transfer(0,path,len) || memchr(path,0,len))return 1;
    path[len]=0;
    if(!isalpha((unsigned char)path[0]) || path[1]!=':' || path[2]!='/' ||
       strchr(path+2,':') || strchr(path,'\\') || strstr(path,"/../"))return 1;
    BLURAY *bd=bd_open(path,NULL);
    if(bd){
        int status=stream_bd(bd,request);
        bd_close(bd);
        if(status>=0)return status;
    }
    ThruDvd d={0};d.selected=-1;
    if(!(d.reader=DVDOpen(path)) || !(d.vmg=ifoOpen(d.reader,0)) ||
       dvdnav_open(&d.nav,path)!=DVDNAV_STATUS_OK || title_scan(&d,request))return 2;
    DvdTitle *t=&d.titles[d.selected];
    Range r={0};
    dvd_file_t *file=open_title(&d,t,&r);
    if(!file)return 3;
    static char meta[256*1024];
    int at=snprintf(meta,sizeof(meta),"{\"menu\":\"unsupported\",\"size\":%lld,\"playlist\":%d,\"titles\":[",r.blocks*2048,t->number);
    int included=0;
    for(int i=0;i<d.count;i++){
        DvdTitle *v=d.titles+i;
        Range track={0};
        if(i!=d.selected){
            dvd_file_t *candidate=open_title(&d,v,&track);
            if(!candidate)continue;
            DVDCloseFile(candidate);
        }
        if(at<0 || at>sizeof(meta)-300)return 4;
        at+=snprintf(meta+at,sizeof(meta)-at,
            "%s{\"playlist\":%d,\"dvd_title\":%d,\"duration_ms\":%lld,\"chapters\":%d,\"width\":%d,\"height\":%d,\"audio\":%d,\"subtitles\":%d}",
            included++?",":"",v->number,v->number,(long long)v->duration/90,v->chapters,v->width,v->height,v->audio,v->subtitles);
    }
    if(!included || at<0 || at>=sizeof(meta)-3)return 4;
    ifo_handle_t *v=ifoOpen(d.reader,t->vts);
    vts_tmap_t *map=(v && v->vts_tmapt && v->vts_tmapt->tmap && r.pgcn<=v->vts_tmapt->nr_of_tmaps)
        ? &v->vts_tmapt->tmap[r.pgcn-1] : NULL;
    at+=snprintf(meta+at,sizeof(meta)-at,"],\"interval\":%d,\"addresses\":[0",map?1000*map->tmu:0);
    if(map && map->tmu && map->map_ent && map->nr_of_entries<=14000){
        for(int i=0;i<map->nr_of_entries;i++){
            uint32_t sector=map->map_ent[i]&0x7fffffff;
            int64_t base=0,byte=-1;
            for(int k=0;k<r.count;k++){
                Segment s=r.spans[k];
                if(sector>=s.first && sector-s.first<s.count){byte=(base+sector-s.first)*2048;break;}
                base+=s.count;
            }
            if(at<0 || at>sizeof(meta)-32)return 4;
            at+=snprintf(meta+at,sizeof(meta)-at,",%lld",(long long)byte);
        }
    }
    if(v)ifoClose(v);
    memcpy(meta+at,"]}",2);
    if(!reply(meta,at+2))return 5;
    static uint8_t buf[65*2048];
    int64_t offset;
    while(transfer(0,&offset,8) && transfer(0,&len,4)){
        if(!fetch(file,&r,offset,buf,len) || !reply(buf+offset%2048,len))break;
    }
    DVDCloseFile(file);
    for(int i=0;i<d.count;i++)free(d.titles[i].ends);
    ifoClose(d.vmg);dvdnav_close(d.nav);DVDClose(d.reader);
    return 0;
}
