/* SPDX-License-Identifier: GPL-3.0-or-later */
/* The test VM's sound (see make-vm.sh): ALSA's card 0 is a loopback card, on
 * which programs play through FunKey-OS's /etc/asound.conf as they would on
 * the console's codec. This copies what they play, from the loopback's
 * capture side, to the VM's sound card, which QEMU records (run.sh).
 *
 * usage: sndfwd <capture device> <playback device>, e.g. hw:0,1 plughw:1
 *
 * The VM's sound card (virtio-snd) can stop consuming for good after an
 * underrun: the stream stays RUNNING and its position stops moving. Programs
 * playing on it directly then hang in their next write or when they close the
 * device (SDL does both). Here such a stall only stops the copy: after a
 * second without room, the stream is reset.
 */
#include <alsa/asoundlib.h>
#include <stdio.h>

#define RATE 44100 /* what audio-sdl asks SDL for */
#define CHANNELS 2
#define FRAMES 2048
#define CAPTURE_LATENCY_US 200000
#define PLAYBACK_LATENCY_US 500000
#define STALL_MS 1000

static snd_pcm_t *open_pcm(const char *name, snd_pcm_stream_t stream, unsigned int latency_us)
{
    snd_pcm_t *pcm;
    int err = snd_pcm_open(&pcm, name, stream, 0);
    if (err == 0)
        err = snd_pcm_set_params(pcm, SND_PCM_FORMAT_S16_LE, SND_PCM_ACCESS_RW_INTERLEAVED, CHANNELS, RATE, 1,
                                 latency_us);
    if (err == 0 && stream == SND_PCM_STREAM_CAPTURE) {
        /* snd_pcm_set_params() starts a capture only once a whole buffer is
         * asked for: start it with the first read instead. */
        snd_pcm_sw_params_t *sw;
        snd_pcm_sw_params_alloca(&sw);
        err = snd_pcm_sw_params_current(pcm, sw);
        if (err == 0)
            err = snd_pcm_sw_params_set_start_threshold(pcm, sw, 1);
        if (err == 0)
            err = snd_pcm_sw_params(pcm, sw);
    }
    if (err < 0) {
        fprintf(stderr, "sndfwd: %s: %s\n", name, snd_strerror(err));
        return NULL;
    }
    return pcm;
}

/* After an error (an overrun, an underrun, a stall): reset the stream. 0 to go
 * on, -1 to give up. */
static int recover(snd_pcm_t *pcm, int err, const char *what)
{
    static unsigned long count;

    if (snd_pcm_recover(pcm, err, 1) < 0) {
        snd_pcm_drop(pcm);
        if (snd_pcm_prepare(pcm) < 0) {
            fprintf(stderr, "sndfwd: %s: %s\n", what, snd_strerror(err));
            return -1;
        }
    }
    if (++count % 50 == 1)
        fprintf(stderr, "sndfwd: %lu recover(s) so far, the last one %s: %s\n", count, what, snd_strerror(err));
    return 0;
}

int main(int argc, char **argv)
{
    static short buf[FRAMES * CHANNELS];
    snd_pcm_t *in, *out;

    if (argc != 3) {
        fprintf(stderr, "usage: sndfwd <capture device> <playback device>\n");
        return 2;
    }
    in = open_pcm(argv[1], SND_PCM_STREAM_CAPTURE, CAPTURE_LATENCY_US);
    out = open_pcm(argv[2], SND_PCM_STREAM_PLAYBACK, PLAYBACK_LATENCY_US);
    if (in == NULL || out == NULL)
        return 1;
    fprintf(stderr, "sndfwd: %s -> %s, %d Hz\n", argv[1], argv[2], RATE);
    for (;;) {
        snd_pcm_sframes_t n = snd_pcm_readi(in, buf, FRAMES);
        if (n < 0) {
            if (recover(in, (int)n, "reading") < 0)
                return 1;
            continue;
        }
        const short *p = buf;
        while (n > 0) {
            snd_pcm_sframes_t w;
            if (snd_pcm_state(out) == SND_PCM_STATE_RUNNING && snd_pcm_wait(out, STALL_MS) == 0)
                w = -ETIMEDOUT;
            else
                w = snd_pcm_writei(out, p, (snd_pcm_uframes_t)n);
            if (w < 0) {
                if (recover(out, (int)w, "writing") < 0)
                    return 1;
                continue;
            }
            p += w * CHANNELS;
            n -= w;
        }
    }
}
