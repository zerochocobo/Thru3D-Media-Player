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
#include <file/filesystem.h>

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
// An image that is not a local file: the player holds the connection, and is asked for each piece.
static int64_t distant=-1,title_at,menu_at; // its size, and where each of its two readers is
static int distant_read(int64_t offset,void *buf,int n){
    struct {uint32_t mark,len;int64_t offset;} ask={0xfffffffeu,(uint32_t)n,offset};
    uint32_t got=0;
    return offset>=0 && n>0 && offset<=distant-n && transfer(1,&ask,16) && transfer(0,&got,4) && got==(uint32_t)n && transfer(0,buf,n);
}
static int distant_seek(void *p,uint64_t at){*(int64_t*)p=(int64_t)at;return at<=(uint64_t)distant?0:-1;}
static int distant_bytes(void *p,void *buf,int n){
    int64_t *at=p;
    if(n>distant-*at)n=(int)(distant-*at);
    if(n<=0)return 0;
    for(int done=0;done<n;){
        const int step=n-done>1048576?1048576:n-done;
        if(!distant_read(*at+done,(char*)buf+done,step))return -1;
        done+=step;
    }
    *at+=n;
    return n;
}
static int distant_blocks(void *p,void *buf,int lba,int count){
    int64_t at=(int64_t)lba*2048;
    const int n=distant_bytes(&at,buf,count*2048);
    return n<0?-1:n/2048;
}
static dvd_reader_stream_cb dvd_calls={distant_seek,distant_bytes,NULL};
static dvdnav_stream_cb nav_calls={distant_seek,distant_bytes,NULL};

static int menu; // the disc's own menu instead of a title
#include "disc_menu.h"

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

// A 3D title keeps both eyes of every clip in BDMV/STREAM/SSIF. One that has it for only some of its
// clips plays as 2D. The same rule as title_views() in ffmpeg_bd_mvc.c.
static uint8_t paired[100000/8];
static void list_pairs(BLURAY *bd){
    BD_DIR_H *dir=bd_open_dir(bd,"BDMV/STREAM/SSIF");
    BD_DIRENT entry;
    if(!dir)return;
    for(int n=0;n<8192 && !dir->read(dir,&entry);n++){
        char *end;
        long clip=strtol(entry.d_name,&end,10);
        if(end==entry.d_name+5 && !_stricmp(end,".ssif") && clip>=0)paired[clip>>3]|=1u<<(clip&7);
    }
    dir->close(dir);
}
static int both_eyes(const BLURAY_TITLE_INFO *t){
    for(uint32_t i=0;i<t->clip_count;i++){
        long clip=strtol(t->clips[i].clip_id,NULL,10);
        if(clip<0 || clip>=100000 || !(paired[clip>>3]&1u<<(clip&7)))return 0;
    }
    return t->clip_count>0;
}

// Backups often keep the AACS folder after their streams were decrypted. The same test as
// streams_are_clear() in ffmpeg_bd_mvc.c: nothing is decrypted here, a protected disc is still refused.
static int unit_is_clear(BD_FILE_H *file,int64_t offset){
    uint8_t unit[6144];
    if(file->seek(file,offset,SEEK_SET)<0 || file->read(file,unit,sizeof(unit))!=sizeof(unit))return 0;
    for(int i=0;i<(int)sizeof(unit);i+=192)if((unit[i]&0xc0) || unit[i+4]!=0x47)return 0;
    return 1;
}
static int streams_are_clear(BLURAY *bd){
    BD_DIR_H *dir=bd_open_dir(bd,"BDMV/STREAM");
    BD_DIRENT entry;
    char largest[2][16]={{0}},path[64];
    int64_t sizes[2]={0};
    if(!dir)return 0;
    for(int n=0;n<8192 && !dir->read(dir,&entry);n++){
        if(strlen(entry.d_name)!=10 || _stricmp(entry.d_name+5,".m2ts"))continue;
        snprintf(path,sizeof(path),"BDMV/STREAM/%s",entry.d_name);
        BD_FILE_H *file=bd_open_file_dec(bd,path);
        if(!file)continue;
        const int64_t size=file->seek(file,0,SEEK_END)<0?0:file->tell(file);
        file->close(file);
        const int at=size>sizes[0]?0:size>sizes[1]?1:2;
        if(at==0){sizes[1]=sizes[0];memcpy(largest[1],largest[0],sizeof(largest[0]));}
        if(at<2){sizes[at]=size;memcpy(largest[at],entry.d_name,11);}
    }
    dir->close(dir);
    int checked=0;
    for(;checked<2 && sizes[checked]>=6144;checked++){
        snprintf(path,sizeof(path),"BDMV/STREAM/%s",largest[checked]);
        BD_FILE_H *file=bd_open_file_dec(bd,path);
        if(!file)return 0;
        const int64_t size=sizes[checked];
        const int clear=unit_is_clear(file,0) && unit_is_clear(file,size/2/6144*6144) && unit_is_clear(file,(size/6144-1)*6144);
        file->close(file);
        if(!clear)return 0;
    }
    return checked>0;
}

// Discs often lose their menu when they are copied: a cut MovieObject.bdmv starts nothing.
static int movie_objects_valid(BLURAY *bd){
    static const char *const names[]={"BDMV/MovieObject.bdmv","BDMV/BACKUP/MovieObject.bdmv"};
    for(int i=0;i<2;i++){
        uint8_t h[48];
        BD_FILE_H *file=bd_open_file_dec(bd,names[i]);
        if(!file)continue;
        const int64_t size=file->seek(file,0,SEEK_END)<0?0:file->tell(file);
        const int valid=file->seek(file,0,SEEK_SET)>=0 && file->read(file,h,sizeof(h))==sizeof(h) && !memcmp(h,"MOBJ",4) &&
            size-44>=(int64_t)((uint32_t)h[40]<<24|h[41]<<16|h[42]<<8|h[43]);
        file->close(file);
        if(valid)return 1;
    }
    return 0;
}

// What the disc's own tables call the tracks of the film to play, which its stream does not say: the stream's id, the
// language, and who a sound track is for (1 those who cannot see the picture, 2 a commentary).
static char spoken[8192];
static int spoken_size;
static void track(int id,const char *lang,int use){
    int size=0;
    while(size<3 && islower((unsigned char)lang[size]))size++;
    if(size<2 || spoken_size>(int)sizeof(spoken)-64)return;
    spoken_size+=snprintf(spoken+spoken_size,sizeof(spoken)-spoken_size,"%s[%d,\"%.*s\",%d]",spoken_size?",":"",id,size,lang,use);
}

static void name_bd(BLURAY *bd,int title){
    BLURAY_TITLE_INFO *t=bd_get_title_info(bd,title,0);
    if(t && t->clip_count){
        const BLURAY_CLIP_INFO *clip=t->clips;
        for(int i=0;i<clip->audio_stream_count;i++)track(clip->audio_streams[i].pid,(const char*)clip->audio_streams[i].lang,0);
        for(int i=0;i<clip->pg_stream_count;i++)track(clip->pg_streams[i].pid,(const char*)clip->pg_streams[i].lang,0);
    }
    if(t)bd_free_title_info(t);
}

static void name_dvd(ifo_handle_t *v,int pgcn){
    static const int first[]={0x80,0,0x1c0,0x1c0,0xa0,0,0x88,0}; // by the format of the sound
    if(!v || !v->vtsi_mat || !v->vts_pgcit || pgcn<1 || pgcn>v->vts_pgcit->nr_of_pgci_srp)return;
    const pgc_t *pg=v->vts_pgcit->pgci_srp[pgcn-1].pgc;
    if(!pg)return;
    for(int i=0;i<v->vtsi_mat->nr_of_vts_audio_streams && i<8;i++){
        const audio_attr_t *a=&v->vtsi_mat->vts_audio_attr[i];
        const char lang[]={(char)(a->lang_code>>8),(char)a->lang_code,0};
        if((pg->audio_control[i]&0x8000) && first[a->audio_format] && a->lang_type==1)
            track(first[a->audio_format]+((pg->audio_control[i]>>8)&7),lang,a->code_extension==2?1:a->code_extension==3 || a->code_extension==4?2:0);
    }
    const int wide=v->vtsi_mat->vts_video_attr.display_aspect_ratio==3;
    for(int i=0;i<v->vtsi_mat->nr_of_vts_subp_streams && i<32;i++){
        const subp_attr_t *s=&v->vtsi_mat->vts_subp_attr[i];
        const char lang[]={(char)(s->lang_code>>8),(char)s->lang_code,0};
        if((pg->subp_control[i]&0x80000000u) && s->type==1)track(0x20+((pg->subp_control[i]>>(wide?16:24))&31),lang,0);
    }
}

static int stream_bd(BLURAY *bd,int request){
    static const int heights[]={0,480,576,480,1080,720,1080,576,2160};
    const BLURAY_DISC_INFO *info=bd_get_disc_info(bd);
    if(!info || !info->bluray_detected)return -1;
    if((info->aacs_detected || info->bdplus_detected) && !streams_are_clear(bd))return 2;
    uint32_t count=bd_get_titles(bd,TITLES_RELEVANT,0);
    int selected=-1,playlist=-1,at=0,clips=0,stereo=0;
    uint64_t duration=0;
    list_pairs(bd);
    static char titles[250*1024],meta[264*1024];
    for(uint32_t i=0;i<count;i++){
        BLURAY_TITLE_INFO *t=bd_get_title_info(bd,i,0);
        if(!t)continue;
        if(t->duration && t->clip_count){
            const int eyes=both_eyes(t);
            // A 3D edition up to two seconds shorter than the 2D one of the same film is still the film to play.
            const uint64_t rank=t->duration+(eyes && t->duration>=30*90000 ? 2*90000 : 0);
            if((request<0 && rank>duration) || (request>=0 && t->playlist==(uint32_t)request)){
                selected=i;playlist=t->playlist;duration=rank;clips=t->clip_count;stereo=eyes;
            }
            const unsigned format=t->clips[0].video_stream_count ? t->clips[0].video_streams[0].format : 0;
            int n=snprintf(titles+at,sizeof(titles)-at,
                "%s{\"playlist\":%u,\"duration_ms\":%llu,\"chapters\":%u,\"height\":%d,\"stereo\":%s,\"audio\":%u,\"subtitles\":%u}",
                at?",":"",t->playlist,(unsigned long long)t->duration/90,t->chapter_count,
                format<9?heights[format]:0,eyes?"true":"false",
                (unsigned)t->clips[0].audio_stream_count,(unsigned)t->clips[0].pg_stream_count);
            if(n<=0 || n>=sizeof(titles)-at){bd_free_title_info(t);return 4;}
            at+=n;
        }
        bd_free_title_info(t);
    }
    if(selected<0)return 3;
    // An unpacked 3D disc can hold its films only as interleaved pairs, with empty files for one eye.
    // Nothing is served from those here: the player reads the disc as one image.
    const char *kind=!info->top_menu_supported || !info->top_menu ? (info->bdj_detected?"bdj":"none") : info->top_menu->bdj?"bdj":movie_objects_valid(bd)?"hdmv":"none";
    int64_t size=bd_select_title(bd,selected) ? (int64_t)bd_get_title_size(bd) : 0;
    if(size<=0 && !info->content_exist_3D)return 3;
    name_bd(bd,selected);
    int n=snprintf(meta,sizeof(meta),"{\"menu\":\"%s\",\"bluray\":true,\"stereo\":%s,\"clips\":%d,\"size\":%lld,\"playlist\":%d,"
        "\"titles\":[%s],\"tracks\":[%s],\"interval\":0,\"addresses\":[0]}",kind,stereo?"true":"false",clips,size,playlist,titles,spoken);
    if(size<0 || n<=0 || n>=sizeof(meta))return 5;
    // Opened before the answer: the player's first question comes at once, and must not meet one of ours.
    if(menu && (strcmp(kind,"hdmv") || !bd_menu_open(bd)))return 6;
    if(!reply(meta,n))return 5;
    if(menu)return serve_menu(NULL);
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
    if(request==-2){menu=1;request=-1;}
    if(path[0]=='?')distant=_strtoi64(path+1,NULL,10);
    else if(!(isalpha((unsigned char)path[0]) && path[1]==':' && path[2]=='/') && !(path[0]=='/' && path[1]=='/' && isalnum((unsigned char)path[2])))return 1;
    if(distant<0 && (strchr(path+2,':') || strchr(path,'\\') || strstr(path,"/../")))return 1;
    BLURAY *bd=distant<0?bd_open(path,NULL):bd_init();
    if(bd && distant>=0 && !bd_open_stream(bd,NULL,distant_blocks)){bd_close(bd);bd=NULL;}
    if(bd){
        int status=stream_bd(bd,request);
        bd_close(bd);
        if(status>=0)return status;
    }
    ThruDvd d={0};d.selected=-1;
    if(!(d.reader=distant<0?DVDOpen(path):DVDOpenStream(&title_at,&dvd_calls)) || !(d.vmg=ifoOpen(d.reader,0)) ||
       (distant<0?dvdnav_open(&d.nav,path):dvdnav_open_stream(&d.nav,&menu_at,&nav_calls))!=DVDNAV_STATUS_OK || title_scan(&d,request))return 2;
    DvdTitle *t=&d.titles[d.selected];
    Range r={0};
    dvd_file_t *file=open_title(&d,t,&r);
    if(!file)return 3;
    static char meta[264*1024];
    int at=snprintf(meta,sizeof(meta),"{\"menu\":\"%s\",\"size\":%lld,\"playlist\":%d,\"titles\":[",d.has_menu?"dvd":"none",r.blocks*2048,t->number);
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
    name_dvd(v,r.pgcn);
    if(at>sizeof(meta)-sizeof(spoken)-300)return 4;
    at+=snprintf(meta+at,sizeof(meta)-at,"],\"tracks\":[%s],\"interval\":%d,\"addresses\":[0",spoken,map?1000*map->tmu:0);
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
    if(menu){DVDCloseFile(file);if(!dvd_menu_open(&d))return 6;}
    if(!reply(meta,at+2))return 5;
    if(menu)return serve_menu(&d);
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
