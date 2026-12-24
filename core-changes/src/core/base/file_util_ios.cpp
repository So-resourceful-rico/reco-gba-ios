// iOS-specific replacement for file_util_desktop.cpp.
//
// The desktop implementation scans zip/7z/rar archives through fex, which drags
// bzip2 and liblzma into the link. An iOS app imports a single ROM file (or
// passes ROM bytes directly to CPULoadRomData), so archive support is not
// useful there. Keeping this implementation independent of fex lets the core
// link against only zlib from the iOS SDK.

#include "core/base/file_util.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <strings.h>

#include "core/base/internal/memgzio.h"
#include "core/base/message.h"

namespace {

constexpr int kMaxCartSize = 0x8000000;  // 128 MB

int utilGetSize(int size) {
    int result = 1;
    while (result < size)
        result <<= 1;
    return result;
}

bool utilIsGzipFile(const char* file) {
    const char* dot = strrchr(file, '.');
    if (!dot)
        return false;
    return strcasecmp(dot, ".gz") == 0 || strcasecmp(dot, ".z") == 0;
}

}  // namespace

uint8_t* utilLoad(const char* file, bool (*accept)(const char*), uint8_t* data, int& size) {
    if (!file || !accept || !accept(file))
        return nullptr;

    FILE* fp = utilOpenFile(file, "rb");
    if (!fp) {
        systemMessage(MSG_CANNOT_OPEN_FILE, N_("Cannot open file %s: %s"), file, "iOS");
        return nullptr;
    }

    if (fseek(fp, 0, SEEK_END) != 0) {
        fclose(fp);
        return nullptr;
    }
    long fileSize = ftell(fp);
    if (fileSize <= 0 || fileSize > kMaxCartSize) {
        fclose(fp);
        return nullptr;
    }
    rewind(fp);

    if (size == 0)
        size = static_cast<int>(fileSize);
    if (size > kMaxCartSize) {
        fclose(fp);
        return nullptr;
    }

    const int readSize = fileSize < size ? static_cast<int>(fileSize) : size;
    uint8_t* image = data;
    bool allocated = false;
    if (!image) {
        image = static_cast<uint8_t*>(malloc(utilGetSize(readSize)));
        if (!image) {
            fclose(fp);
            systemMessage(MSG_OUT_OF_MEMORY, N_("Failed to allocate memory for %s"), "ROM");
            return nullptr;
        }
        allocated = true;
    }

    size_t bytesRead = fread(image, 1, static_cast<size_t>(readSize), fp);
    fclose(fp);

    if (bytesRead != static_cast<size_t>(readSize)) {
        if (allocated)
            free(image);
        systemMessage(MSG_ERROR_READING_IMAGE, N_("Error reading image from %s: %s"), file, "iOS");
        return nullptr;
    }

    size = static_cast<int>(fileSize);
    return image;
}

IMAGE_TYPE utilFindType(const char* file) {
    if (utilIsGBAImage(file))
        return IMAGE_GBA;
    if (utilIsGBImage(file))
        return IMAGE_GB;
    return IMAGE_UNKNOWN;
}

void utilStripDoubleExtension(const char* file, char* buffer, size_t len) {
    if (len == 0)
        return;
    strncpy(buffer, file, len - 1);
    buffer[len - 1] = '\0';

    if (buffer != file && utilIsGzipFile(file)) {
        char* dot = strrchr(buffer, '.');
        if (dot)
            *dot = '\0';
    }
}

int(ZEXPORT* utilGzWriteFunc)(gzFile, const voidp, unsigned int) = nullptr;
int(ZEXPORT* utilGzReadFunc)(gzFile, voidp, unsigned int) = nullptr;
int(ZEXPORT* utilGzCloseFunc)(gzFile) = nullptr;
z_off_t(ZEXPORT* utilGzSeekFunc)(gzFile, z_off_t, int) = nullptr;

gzFile utilAutoGzOpen(const char* file, const char* mode) {
    return gzopen(file, mode);
}

gzFile utilGzOpen(const char* file, const char* mode) {
    utilGzWriteFunc =
        (int(ZEXPORT*)(gzFile, void* const, unsigned int))gzwrite;
    utilGzReadFunc = gzread;
    utilGzCloseFunc = gzclose;
    utilGzSeekFunc = gzseek;
    return utilAutoGzOpen(file, mode);
}

gzFile utilMemGzOpen(char* memory, int available, const char* mode) {
    utilGzWriteFunc = memgzwrite;
    utilGzReadFunc = memgzread;
    utilGzCloseFunc = memgzclose;
    utilGzSeekFunc = memgzseek;
    return memgzopen(memory, available, mode);
}

int utilGzWrite(gzFile file, const voidp buffer, unsigned int len) {
    return utilGzWriteFunc(file, buffer, len);
}

int utilGzRead(gzFile file, voidp buffer, unsigned int len) {
    return utilGzReadFunc(file, buffer, len);
}

int utilGzClose(gzFile file) {
    return utilGzCloseFunc(file);
}

z_off_t utilGzSeek(gzFile file, z_off_t offset, int whence) {
    return utilGzSeekFunc(file, offset, whence);
}

long utilGzMemTell(gzFile file) {
    return memtell(file);
}

void utilWriteData(gzFile file, variable_desc* data) {
    while (data->address) {
        utilGzWrite(file, data->address, data->size);
        data++;
    }
}

void utilReadData(gzFile file, variable_desc* data) {
    while (data->address) {
        utilGzRead(file, data->address, data->size);
        data++;
    }
}

void utilReadDataSkip(gzFile file, variable_desc* data) {
    while (data->address) {
        utilGzSeek(file, data->size, SEEK_CUR);
        data++;
    }
}

int utilReadInt(gzFile file) {
    int value = 0;
    utilGzRead(file, &value, sizeof(value));
    return value;
}

void utilWriteInt(gzFile file, int value) {
    utilGzWrite(file, &value, sizeof(value));
}
