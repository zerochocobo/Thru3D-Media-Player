
    s->test=std::thread([ptr=s.get()]{
        FILE *test=_wfopen(SAMPLE_PATH,L"rb");
        if(!test) return;
        Sleep(150);
        running(ptr,true);
        event(ptr,"audio_format","4:1024");
        auto start=std::chrono::steady_clock::now();
        for (;;) {
            uint64_t ns=0; int codec=0,len=0;
            if(ptr->closing.load() || fread(&ns,8,1,test)!=1 || fread(&codec,4,1,test)!=1 || fread(&len,4,1,test)!=1 || len<=0 || len>1048576) break;
            std::vector<unsigned char> data(len);
            if(fread(data.data(),1,len,test)!=len) break;
            std::this_thread::sleep_until(start+std::chrono::nanoseconds(ns));
            packet(ptr,codec==264,data.data(),len,1000000000+ns,codec);
        }
        fclose(test);
        Sleep(350);
        running(ptr,false);
    });
