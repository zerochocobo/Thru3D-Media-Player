#pragma once
static bool transfer(HANDLE pipe, void* ptr, DWORD bytes, bool send) {
    auto p = static_cast<uint8_t*>(ptr);
    while (bytes) {
        DWORD done = 0;
        if (!(send ? WriteFile(pipe, p, bytes, &done, nullptr) : ReadFile(pipe, p, bytes, &done, nullptr)) || !done)
            return false;
        bytes -= done;
        p += done;
    }
    return true;
}
