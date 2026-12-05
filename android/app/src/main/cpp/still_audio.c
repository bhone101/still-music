#include <jni.h>
#include <errno.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/error.h>
#include <libavutil/mem.h>
#include <libswresample/swresample.h>

typedef struct {
    int fd;
    int stream;
    int eof;
    int sent_eof;
    AVIOContext *io;
    AVFormatContext *format;
    AVCodecContext *codec;
    AVPacket *packet;
    AVFrame *frame;
    SwrContext *resampler;
    uint8_t *pcm;
    unsigned capacity;
    int available;
    int consumed;
    int64_t frames_read;
    int64_t frame_count;
} Decoder;

static int read_file(void *opaque, uint8_t *buffer, int count) {
    Decoder *d = opaque;
    ssize_t n;
    do { n = read(d->fd, buffer, count); } while (n < 0 && errno == EINTR);
    return n > 0 ? (int)n : n == 0 ? AVERROR_EOF : AVERROR(errno);
}

static int64_t seek_file(void *opaque, int64_t offset, int whence) {
    Decoder *d = opaque;
    if (whence == AVSEEK_SIZE) {
        off_t position = lseek(d->fd, 0, SEEK_CUR);
        if (position < 0) return AVERROR(errno);
        off_t size = lseek(d->fd, 0, SEEK_END);
        if (lseek(d->fd, position, SEEK_SET) < 0 || size < 0) return AVERROR(errno);
        return size;
    }
    off_t result = lseek(d->fd, offset, whence & ~AVSEEK_FORCE);
    return result >= 0 ? result : AVERROR(errno);
}

static void close_decoder(Decoder *d) {
    if (!d) return;
    avcodec_free_context(&d->codec);
    avformat_close_input(&d->format);
    if (d->io) av_freep(&d->io->buffer);
    avio_context_free(&d->io);
    av_packet_free(&d->packet);
    av_frame_free(&d->frame);
    swr_free(&d->resampler);
    av_free(d->pcm);
    if (d->fd >= 0) close(d->fd);
    free(d);
}

static void throw_io(JNIEnv *env, int error) {
    char text[AV_ERROR_MAX_STRING_SIZE];
    av_strerror(error, text, sizeof(text));
    jclass type = (*env)->FindClass(env, "java/io/IOException");
    if (type) (*env)->ThrowNew(env, type, text);
}

static Decoder *open_decoder(int fd, int *status) {
    Decoder *d = calloc(1, sizeof(*d));
    if (!d) { *status = AVERROR(ENOMEM); return NULL; }
    d->fd = dup(fd);
    int error = AVERROR(errno);
    if (d->fd < 0) goto fail;
    uint8_t *buffer = av_malloc(32768);
    if (!buffer) { error = AVERROR(ENOMEM); goto fail; }
    d->io = avio_alloc_context(buffer, 32768, 0, d, read_file, NULL, seek_file);
    if (!d->io) { av_free(buffer); error = AVERROR(ENOMEM); goto fail; }
    if (lseek(d->fd, 0, SEEK_CUR) < 0) d->io->seekable = 0;
    d->format = avformat_alloc_context();
    if (!d->format) { error = AVERROR(ENOMEM); goto fail; }
    d->format->pb = d->io;
    d->format->flags |= AVFMT_FLAG_CUSTOM_IO;
    d->format->probesize = 4 * 1024 * 1024;
    d->format->max_analyze_duration = 3 * AV_TIME_BASE;
    if ((error = avformat_open_input(&d->format, NULL, NULL, NULL)) < 0) goto fail;
    if ((error = avformat_find_stream_info(d->format, NULL)) < 0) goto fail;
    const AVCodec *decoder = NULL;
    d->stream = av_find_best_stream(d->format, AVMEDIA_TYPE_AUDIO, -1, -1, &decoder, 0);
    if (d->stream < 0) { error = d->stream; goto fail; }
    AVStream *stream = d->format->streams[d->stream];
    d->codec = avcodec_alloc_context3(decoder);
    d->packet = av_packet_alloc();
    d->frame = av_frame_alloc();
    if (!d->codec || !d->packet || !d->frame) { error = AVERROR(ENOMEM); goto fail; }
    if ((error = avcodec_parameters_to_context(d->codec, stream->codecpar)) < 0) goto fail;
    d->codec->err_recognition = AV_EF_CRCCHECK | AV_EF_EXPLODE;
    if ((error = avcodec_open2(d->codec, decoder, NULL)) < 0) goto fail;
    if (d->codec->sample_rate <= 0 || d->codec->ch_layout.nb_channels <= 0 ||
        d->codec->ch_layout.nb_channels > 32) { error = AVERROR_INVALIDDATA; goto fail; }
    d->frame_count = stream->duration > 0 ?
        av_rescale_q(stream->duration, stream->time_base, (AVRational){1, d->codec->sample_rate}) : 0;
    AVChannelLayout layout = d->codec->ch_layout;
    if (layout.order == AV_CHANNEL_ORDER_UNSPEC) av_channel_layout_default(&layout, layout.nb_channels);
    if ((error = swr_alloc_set_opts2(&d->resampler, &layout, AV_SAMPLE_FMT_S16, d->codec->sample_rate,
                               &layout, d->codec->sample_fmt, d->codec->sample_rate, 0, NULL)) < 0) goto fail;
    if ((error = swr_init(d->resampler)) < 0) goto fail;
    return d;
fail:
    close_decoder(d);
    *status = error;
    return NULL;
}

JNIEXPORT jlong JNICALL Java_com_stillmusic_player_NativeAudio_open(JNIEnv *env, jobject self, jint fd) {
    int error;
    Decoder *d = open_decoder(fd, &error);
    if (!d) throw_io(env, error);
    return (jlong)(intptr_t)d;
}

static int next_frame(Decoder *d) {
    while (1) {
        int error = avcodec_receive_frame(d->codec, d->frame);
        if (error != AVERROR(EAGAIN)) return error;
        if (d->eof) {
            if (d->sent_eof) return AVERROR_BUG;
            d->sent_eof = 1;
            error = avcodec_send_packet(d->codec, NULL);
            if (error < 0) return error;
            continue;
        }
        error = av_read_frame(d->format, d->packet);
        if (error == AVERROR_EOF) { d->eof = 1; continue; }
        if (error < 0) return error;
        if (d->packet->stream_index == d->stream) {
            if (d->packet->flags & AV_PKT_FLAG_CORRUPT) error = AVERROR_INVALIDDATA;
            else error = avcodec_send_packet(d->codec, d->packet);
        }
        av_packet_unref(d->packet);
        if (error < 0) return error;
    }
}

static int fill(Decoder *d) {
    int error = d->frame->nb_samples > 0 ? 0 : next_frame(d);
    if (error < 0) return error;
    if (d->frame->flags & AV_FRAME_FLAG_CORRUPT) return AVERROR_INVALIDDATA;
    const int bytes_per_frame = 2 * d->codec->ch_layout.nb_channels;
    int capacity = swr_get_out_samples(d->resampler, d->frame->nb_samples);
    if (capacity <= 0 || capacity > (16 * 1024 * 1024) / bytes_per_frame) return AVERROR_INVALIDDATA;
    av_fast_malloc(&d->pcm, &d->capacity, capacity * bytes_per_frame);
    if (!d->pcm) return AVERROR(ENOMEM);
    int frames = swr_convert(d->resampler, &d->pcm, capacity,
        (const uint8_t **)d->frame->extended_data, d->frame->nb_samples);
    av_frame_unref(d->frame);
    if (frames < 0) return frames;
    d->frames_read += frames;
    d->available = frames * bytes_per_frame;
    d->consumed = 0;
    return 0;
}

JNIEXPORT jlongArray JNICALL Java_com_stillmusic_player_NativeAudio_info(JNIEnv *env, jobject self, jlong handle) {
    Decoder *d = (Decoder *)(intptr_t)handle;
    const int bits = d->codec->bits_per_raw_sample > 0 ? d->codec->bits_per_raw_sample : d->codec->bits_per_coded_sample;
    const jlong info[] = {d->codec->sample_rate, d->codec->ch_layout.nb_channels, d->frame_count, bits,
        d->codec->bit_rate > 0 ? d->codec->bit_rate : d->format->bit_rate};
    jlongArray result = (*env)->NewLongArray(env, sizeof(info) / sizeof(*info));
    if (result) (*env)->SetLongArrayRegion(env, result, 0, sizeof(info) / sizeof(*info), info);
    return result;
}

JNIEXPORT jbyteArray JNICALL Java_com_stillmusic_player_NativeAudio_tag(JNIEnv *env, jobject self, jlong handle, jstring key) {
    Decoder *d = (Decoder *)(intptr_t)handle;
    const char *name = (*env)->GetStringUTFChars(env, key, NULL);
    if (!name) return NULL;
    const AVDictionaryEntry *entry = av_dict_get(d->format->metadata, name, NULL, 0);
    if (!entry) entry = av_dict_get(d->format->streams[d->stream]->metadata, name, NULL, 0);
    (*env)->ReleaseStringUTFChars(env, key, name);
    if (!entry) return NULL;
    size_t size = strlen(entry->value);
    if (size > 4096) return NULL;
    jbyteArray result = (*env)->NewByteArray(env, size);
    if (result) (*env)->SetByteArrayRegion(env, result, 0, size, (const jbyte *)entry->value);
    return result;
}

JNIEXPORT jint JNICALL Java_com_stillmusic_player_NativeAudio_read(JNIEnv *env, jobject self, jlong handle,
    jbyteArray buffer, jint offset, jint length) {
    Decoder *d = (Decoder *)(intptr_t)handle;
    while (d->available == d->consumed) {
        int error = fill(d);
        if (error == AVERROR_EOF) return -1;
        if (error < 0) { throw_io(env, error); return -1; }
    }
    int count = FFMIN(length, d->available - d->consumed);
    (*env)->SetByteArrayRegion(env, buffer, offset, count, (const jbyte *)(d->pcm + d->consumed));
    d->consumed += count;
    return count;
}

// A seek starts before the target so the demuxer can restore codec state at a packet boundary.
static int64_t seek_decoder(Decoder *d, int64_t frame) {
    if (frame <= d->codec->sample_rate * 2LL) return 0;
    AVStream *stream = d->format->streams[d->stream];
    const int64_t start = stream->start_time == AV_NOPTS_VALUE ? 0 : stream->start_time;
    int64_t target = av_rescale_q(frame - d->codec->sample_rate, (AVRational){1, d->codec->sample_rate}, stream->time_base);
    int error = av_seek_frame(d->format, d->stream, start + target, AVSEEK_FLAG_BACKWARD);
    if (error < 0) return -1;
    avcodec_flush_buffers(d->codec);
    d->eof = d->sent_eof = d->available = d->consumed = 0;
    error = next_frame(d);
    if (error < 0) return -1;
    const int64_t pts = d->frame->best_effort_timestamp;
    if (pts == AV_NOPTS_VALUE || pts < start) return -1;
    const int64_t found = av_rescale_q(pts - start, stream->time_base, (AVRational){1, d->codec->sample_rate});
    return found;
}

JNIEXPORT jlong JNICALL Java_com_stillmusic_player_NativeAudio_seek(JNIEnv *env, jobject self, jlong handle, jlong frame) {
    return seek_decoder((Decoder *)(intptr_t)handle, frame);
}

JNIEXPORT void JNICALL Java_com_stillmusic_player_NativeAudio_close(JNIEnv *env, jobject self, jlong handle) {
    close_decoder((Decoder *)(intptr_t)handle);
}
