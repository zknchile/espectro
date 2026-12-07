#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <Foundation/Foundation.h>
#include <math.h>
#include <stdatomic.h>
#include <stdio.h>

enum { capacity = 32768 };

typedef struct {
    AudioObjectID tap;
    AudioObjectID device;
    AudioDeviceIOProcID io;
    bool started;
    double sample_rate;
    _Atomic uint64_t written;
    _Atomic uint64_t read;
    float samples[capacity];
} Capture;

static AudioObjectPropertyAddress property(AudioObjectPropertySelector selector) {
    return (AudioObjectPropertyAddress){
        selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
    };
}

static OSStatus find_music(NSMutableArray<NSNumber *> *music) {
    AudioObjectPropertyAddress list = property(kAudioHardwarePropertyProcessObjectList);
    UInt32 bytes = 0;
    OSStatus status = AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &list, 0, NULL, &bytes);
    if (status != noErr || bytes == 0) return status;

    AudioObjectID *processes = malloc(bytes);
    if (!processes) return -108;
    status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &list, 0, NULL, &bytes, processes);
    if (status == noErr) {
        for (size_t index = 0; index < bytes / sizeof(*processes); ++index) {
            AudioObjectPropertyAddress bundle = property(kAudioProcessPropertyBundleID);
            CFStringRef identifier = NULL;
            UInt32 size = sizeof(identifier);
            if (AudioObjectGetPropertyData(processes[index], &bundle, 0, NULL, &size, &identifier) == noErr
                && identifier != NULL) {
                if (CFEqual(identifier, CFSTR("com.apple.Music"))) {
                    [music addObject:@(processes[index])];
                }
                CFRelease(identifier);
            }
        }
    }
    free(processes);
    return status;
}

static OSStatus receive_audio(__unused AudioObjectID device, __unused const AudioTimeStamp *now,
                              const AudioBufferList *input, __unused const AudioTimeStamp *input_time,
                              __unused AudioBufferList *output, __unused const AudioTimeStamp *output_time,
                              void *context) {
    Capture *capture = context;
    if (!input || input->mNumberBuffers == 0) return noErr;
    const AudioBuffer *buffer = &input->mBuffers[0];
    if (!buffer->mData || buffer->mNumberChannels == 0) return noErr;

    const float *samples = buffer->mData;
    size_t channels = buffer->mNumberChannels;
    size_t frames = buffer->mDataByteSize / (sizeof(float) * channels);
    const float *right = channels > 1 ? samples + 1 : NULL;
    size_t right_stride = channels;
    if (!right && input->mNumberBuffers > 1) {
        const AudioBuffer *other = &input->mBuffers[1];
        right_stride = other->mNumberChannels;
        if (other->mData && right_stride && other->mDataByteSize / (sizeof(float) * right_stride) >= frames) {
            right = other->mData;
        }
    }

    uint64_t write = atomic_load_explicit(&capture->written, memory_order_relaxed);
    uint64_t read = atomic_load_explicit(&capture->read, memory_order_acquire);
    size_t room = capacity - (write - read);
    if (frames > room) frames = room;

    for (size_t frame = 0; frame < frames; ++frame) {
        float left = samples[frame * channels];
        float value = right ? 0.5f * (left + right[frame * right_stride]) : left;
        capture->samples[(write + frame) % capacity] = isfinite(value) ? value : 0.0f;
    }
    atomic_store_explicit(&capture->written, write + frames, memory_order_release);
    return noErr;
}

void espectro_capture_stop(Capture *capture) {
    if (capture->started) AudioDeviceStop(capture->device, capture->io);
    if (capture->io) AudioDeviceDestroyIOProcID(capture->device, capture->io);
    if (capture->device) AudioHardwareDestroyAggregateDevice(capture->device);
    if (capture->tap) AudioHardwareDestroyProcessTap(capture->tap);
    free(capture);
}

Capture *espectro_capture_start(char *error, size_t error_length) {
    @autoreleasepool {
        NSMutableArray<NSNumber *> *music = [NSMutableArray array];
        OSStatus status = find_music(music);
        if (status != noErr) {
            snprintf(error, error_length, "Core Audio no pudo enumerar los procesos (OSStatus %d).", (int)status);
            return NULL;
        }
        if (music.count == 0) {
            snprintf(error, error_length, "Core Audio no detecta Música. Abre la app y reproduce una canción.");
            return NULL;
        }

        Capture *capture = calloc(1, sizeof(*capture));
        if (!capture) {
            snprintf(error, error_length, "No hay memoria para iniciar la captura.");
            return NULL;
        }
        atomic_init(&capture->written, 0);
        atomic_init(&capture->read, 0);

        CATapDescription *description = [[CATapDescription alloc] initStereoMixdownOfProcesses:music];
        description.privateTap = YES;
        description.muteBehavior = CATapUnmuted;
        const char *operation = "crear el tap de Música";
        status = AudioHardwareCreateProcessTap(description, &capture->tap);
        if (status == noErr) {
            operation = "leer el formato del tap";
            AudioStreamBasicDescription format = {0};
            AudioObjectPropertyAddress address = property(kAudioTapPropertyFormat);
            UInt32 bytes = sizeof(format);
            status = AudioObjectGetPropertyData(capture->tap, &address, 0, NULL, &bytes, &format);
            if (status == noErr && (format.mFormatID != kAudioFormatLinearPCM ||
                !(format.mFormatFlags & kAudioFormatFlagIsFloat) ||
                format.mBitsPerChannel != 32 || !isfinite(format.mSampleRate) || format.mSampleRate <= 0)) {
                snprintf(error, error_length, "El tap de Música devolvió un formato PCM incompatible.");
                espectro_capture_stop(capture);
                return NULL;
            }
            capture->sample_rate = format.mSampleRate;
        }
        if (status == noErr) {
            operation = "crear el dispositivo de captura";
            NSDictionary *aggregate = @{
                @kAudioAggregateDeviceNameKey: @"Espectro",
                @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
                @kAudioAggregateDeviceIsPrivateKey: @YES,
                @kAudioAggregateDeviceTapAutoStartKey: @YES,
                @kAudioAggregateDeviceTapListKey: @[@{
                    @kAudioSubTapUIDKey: description.UUID.UUIDString,
                    @kAudioSubTapDriftCompensationKey: @YES
                }]
            };
            status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggregate, &capture->device);
        }
        if (status == noErr) {
            operation = "registrar la recepción de audio";
            status = AudioDeviceCreateIOProcID(capture->device, receive_audio, capture, &capture->io);
        }
        if (status == noErr) {
            operation = "iniciar la recepción de audio";
            status = AudioDeviceStart(capture->device, capture->io);
            capture->started = status == noErr;
        }
        if (status != noErr) {
            snprintf(error, error_length, "Core Audio no pudo %s (OSStatus %d).", operation, (int)status);
            espectro_capture_stop(capture);
            return NULL;
        }
        return capture;
    }
}

double espectro_capture_rate(const Capture *capture) {
    return capture->sample_rate;
}

size_t espectro_capture_read(Capture *capture, float *samples, size_t length) {
    uint64_t read = atomic_load_explicit(&capture->read, memory_order_relaxed);
    uint64_t write = atomic_load_explicit(&capture->written, memory_order_acquire);
    size_t available = write - read;
    if (length > available) length = available;
    for (size_t index = 0; index < length; ++index) {
        samples[index] = capture->samples[(read + index) % capacity];
    }
    atomic_store_explicit(&capture->read, read + length, memory_order_release);
    return length;
}
