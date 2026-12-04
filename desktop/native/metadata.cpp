#include "StillTagBridge.h"
#include <fileref.h>
#include <tpropertymap.h>
#include <flacproperties.h>
#include <mp4properties.h>
#include <wavproperties.h>
#include <aiffproperties.h>
#include <cstring>
#include <string>
#ifdef _WIN32
#include <windows.h>
#endif

// Qt and Python transport paths as UTF-8, including Win32 filenames.
TagLib::FileName still_tag_filename(const char *path) {
#ifdef _WIN32
    if (!path) return TagLib::FileName(L"");
    const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, nullptr, 0);
    if (!size) return TagLib::FileName(L"");
    std::wstring wide(size, L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide.data(), size);
    return TagLib::FileName(wide.c_str());
#else
    return path;
#endif
}

extern "C" {
using TagReceiver = void (*)(const char *, const char *);
using ArtReceiver = void (*)(const char *, size_t);

int desktop_read_tags(const char *path, TagReceiver receive) {
    try {
        TagLib::FileRef file(still_tag_filename(path), true, TagLib::AudioProperties::Average);
        if (file.isNull() || !file.file()->isValid()) return 0;
        for (const auto &pair : file.file()->properties()) {
            receive(pair.first.toCString(true), pair.second.toString("; ").toCString(true));
        }
        if (const auto *p = file.audioProperties()) {
            auto number = [&](const char *key, auto value) { receive(key, std::to_string(value).c_str()); };
            number("_DURATION", p->lengthInMilliseconds() / 1000.0);
            number("_CHANNELS", p->channels());
            number("_RATE", p->sampleRate());
            number("_BITRATE", p->bitrate() * 1000);
            if (const auto *flac = dynamic_cast<const TagLib::FLAC::Properties *>(p)) {
                number("_DEPTH", flac->bitsPerSample());
            } else if (const auto *wav = dynamic_cast<const TagLib::RIFF::WAV::Properties *>(p)) {
                number("_DEPTH", wav->bitsPerSample());
            } else if (const auto *aiff = dynamic_cast<const TagLib::RIFF::AIFF::Properties *>(p)) {
                number("_DEPTH", aiff->bitsPerSample());
            } else if (const auto *mp4 = dynamic_cast<const TagLib::MP4::Properties *>(p)) {
                if (mp4->codec() == TagLib::MP4::Properties::ALAC) {
                    number("_DEPTH", mp4->bitsPerSample());
                    receive("_CODEC", "ALAC");
                }
            }
        }
        return 1;
    } catch (...) { return 0; }
}

void desktop_read_cover(const char *path, ArtReceiver receive) {
    try {
        TagLib::FileRef file(still_tag_filename(path), false);
        if (file.isNull() || !file.file()->isValid()) return;
        TagLib::ByteVector fallback;
        for (const auto &picture : file.file()->complexProperties("PICTURE")) {
            if (!picture.contains("data")) continue;
            const auto data = picture["data"].value<TagLib::ByteVector>();
            if (data.isEmpty() || data.size() > 16 * 1024 * 1024) continue;
            if (picture.contains("pictureType") && picture["pictureType"].value<TagLib::String>() == "Front Cover") {
                receive(data.data(), data.size());
                return;
            }
            if (fallback.isEmpty()) fallback = data;
        }
        if (!fallback.isEmpty()) receive(fallback.data(), fallback.size());
    } catch (...) {}
}

int desktop_write_tags(const char *path, size_t count, const char **keys, const char **values) {
    try {
        TagLib::FileRef file(still_tag_filename(path), false);
        if (file.isNull() || !file.file()->isValid() || file.file()->readOnly()) return 0;
        auto properties = file.file()->properties();
        for (size_t i = 0; i < count; ++i) {
            const TagLib::String key(keys[i], TagLib::String::UTF8);
            if (*values[i]) properties.replace(key, TagLib::StringList(TagLib::String(values[i], TagLib::String::UTF8)));
            else properties.erase(key);
        }
        const auto rejected = file.file()->setProperties(properties);
        for (size_t i = 0; i < count; ++i) {
            if (rejected.contains(TagLib::String(keys[i], TagLib::String::UTF8))) return 0;
        }
        return file.save() ? 1 : 0;
    } catch (...) { return 0; }
}
}
