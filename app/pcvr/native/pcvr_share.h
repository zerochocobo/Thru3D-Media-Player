#pragma once
// A browser page is 14 MB per picture. Read back, copied and uploaded again 60 times a second it filled the
// memory bus, and everything else in the player ran at a third of its speed. Here the picture stays on the
// graphics card: the capture thread draws it into a texture that OpenGL has imported.
#include <array>
#include <atomic>
#include <mutex>
#include <vector>
#include <d3d11.h>
#include <wrl/client.h>
#include "pcvr_io.h"

struct PcvrStorage::Share {
    enum State { FREE, DRAWING, DRAWN, SHOWN };
    struct Slot {
        State state=FREE;
        int64_t ticket=0;
        Microsoft::WRL::ComPtr<ID3D11Texture2D> surface;
        HANDLE handle=nullptr; // belongs to the surface
        unsigned memory=0,texture=0; // of the GL thread
        void *copied=nullptr;
    };
    std::mutex guard;
    std::array<Slot,4> slots;
    std::vector<Slot> old; // the GL thread lets go of these
    int width=0,height=0;
    LUID card{}; // that OpenGL draws with
    std::atomic<bool> unable{false};
    // A driver may import a texture without complaint and still show something else in it. So two known pictures
    // come first: 1 and 3 are drawn and wait for OpenGL to read them back, 4 is proven.
    int trial=0;
    // The capture thread's own. A card too busy to draw is left alone for a while, and for good the third time.
    int strikes=0;
    ULONGLONG rest=0;

    // All of these are for the capture thread, which also lets go of the surfaces: with the last of them goes a
    // whole device, and that takes longer than a frame.
    void offer(const std::array<Slot,4> &fresh,int w,int h) {
        std::array<Slot,4> gone; // released after the lock
        std::lock_guard<std::mutex> lock(guard);
        gone=slots;
        for(auto &slot:slots) {
            slot.surface=nullptr;
            if(slot.memory || slot.texture || slot.copied)old.push_back(slot);
        }
        slots=fresh;
        width=w;height=h;
        if(trial<4)trial=0;
    }
    int tried() {
        std::lock_guard<std::mutex> lock(guard);
        return trial;
    }
    void drawn(int stage) {
        std::lock_guard<std::mutex> lock(guard);
        trial=stage;
    }
    void strike() {
        rest=GetTickCount64()+10000;
        if(++strikes>=3)unable=true;
    }
    // A picture nobody has taken gives way to a newer one.
    bool room() {
        std::lock_guard<std::mutex> lock(guard);
        for(auto &slot:slots)if(slot.state==FREE || slot.state==DRAWN)return true;
        return false;
    }
    int begin() {
        std::lock_guard<std::mutex> lock(guard);
        int found=-1;
        for(int i=0;i<int(slots.size());i++) {
            if(slots[i].state==FREE){found=i;break;}
            if(slots[i].state==DRAWN && (found<0 || slots[i].ticket<slots[found].ticket))found=i;
        }
        if(found>=0)slots[found].state=DRAWING;
        return found;
    }
    int64_t finish(int index,bool drawn) {
        static std::atomic<int64_t> serial{0};
        std::lock_guard<std::mutex> lock(guard);
        auto &slot=slots[index];
        slot.state=drawn?DRAWN:FREE;
        slot.ticket=drawn?++serial*4+index:0;
        return slot.ticket;
    }
};
