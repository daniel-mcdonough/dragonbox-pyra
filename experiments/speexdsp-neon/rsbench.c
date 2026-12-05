/* rsbench: resample N seconds of 44.1 kHz stereo float to 48 kHz with
 * speexdsp quality 1, the way PulseAudio's speex-float-1 does
 * (speex_resampler_process_interleaved_float), and print the CPU time. */
#include <speex/speex_resampler.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <time.h>
int main(int argc, char **argv)
{
	int secs = argc > 1 ? atoi(argv[1]) : 60, err, i;
	enum { IN = 441, OUT = 512 };		/* 10 ms blocks */
	float in[IN * 2], out[OUT * 2];
	SpeexResamplerState *st = speex_resampler_init(2, 44100, 48000, 1, &err);
	struct timespec a, b;
	double sink = 0;
	for (i = 0; i < IN; i++)
		in[2 * i] = in[2 * i + 1] = 0.5f * sinf(i * 0.0627f);
	clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &a);
	for (i = 0; i < secs * 100; i++) {
		spx_uint32_t il = IN, ol = OUT;
		speex_resampler_process_interleaved_float(st, in, &il, out, &ol);
		sink += out[0];
	}
	clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &b);
	double cpu = (b.tv_sec - a.tv_sec) + (b.tv_nsec - a.tv_nsec) / 1e9;
	printf("%d s of audio in %.3f s CPU = %.2f%% of a core (%g)\n",
	       secs, cpu, 100 * cpu / secs, sink);
	return 0;
}
