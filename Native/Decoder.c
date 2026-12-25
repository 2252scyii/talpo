#include "Decoder.h"
#include "c-api.h"
#include <stdlib.h>
#include <string.h>

const void *talpo_open(const char *model, const char *tokens, const char *language) {
    SherpaOnnxOfflineRecognizerConfig c = {0};
    c.feat_config.sample_rate = 16000;
    c.feat_config.feature_dim = 80;
    c.model_config.sense_voice.model = model;
    c.model_config.sense_voice.language = language;
    c.model_config.sense_voice.use_itn = 1;
    c.model_config.tokens = tokens;
    c.model_config.provider = "cpu";
    c.model_config.num_threads = 4;
    c.decoding_method = "greedy_search";
    return SherpaOnnxCreateOfflineRecognizer(&c);
}

char *talpo_decode(const void *handle, const int16_t *audio, int32_t count) {
    if (!handle || !audio || count < 1600 || count > 480000) return NULL;
    const SherpaOnnxOfflineStream *stream = SherpaOnnxCreateOfflineStream(handle);
    if (!stream) return NULL;
    float *samples = calloc((size_t)count+2400,sizeof(float));
    char *copy = NULL;
    if (samples) {
        for (int32_t i=0; i<count; i++) samples[i] = audio[i] / 32768.0f;
        SherpaOnnxAcceptWaveformOffline(stream,16000,samples,count+2400);
        SherpaOnnxDecodeOfflineStream(handle,stream);
        const SherpaOnnxOfflineRecognizerResult *r = SherpaOnnxGetOfflineStreamResult(stream);
        if (r) {
            if (r->text) copy = strdup(r->text);
            SherpaOnnxDestroyOfflineRecognizerResult(r);
        }
        free(samples);
    }
    SherpaOnnxDestroyOfflineStream(stream);
    return copy;
}

void talpo_close(const void *handle) {
    if (handle) SherpaOnnxDestroyOfflineRecognizer(handle);
}
