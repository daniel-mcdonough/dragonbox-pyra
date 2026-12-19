# Post-quantum crypto on the Pyra

> **Type: reference.** What post-quantum cryptography the OMAP5432 and Debian
> trixie give you, what it costs on the A15, and how the pq-crystals Dilithium
> reference code does on it.

Short version: the hardware accelerates none of it. It doesn't need to. Trixie
already uses hybrid post-quantum key exchange by default in ssh and TLS, and
ML-KEM costs about the same as X25519. ML-DSA (Dilithium) signing takes a few
milliseconds. The pq-crystals reference code is correct on the A15 and signs
about twice as fast as OpenSSL's ML-DSA. Use OpenSSL for anything real anyway
(§4).

---

## 1. Hardware

`/proc/cpuinfo` on the Cortex-A15:

    half thumb fastmult vfp edsp thumbee neon vfpv3 tls vfpv4 idiva idivt vfpd32 lpae evtstrm

- **No crypto extensions.** There are no `aes`, `pmull`, `sha1` or `sha2`
  flags. Those arrived with ARMv8. No ARM core has lattice or PQC
  instructions, so nothing is missing here that other chips have.
- **No crypto engine visible to Linux.** On `5.6.19-m4-kbdled-sched`,
  `/proc/crypto` lists only software drivers. The `aess` platform driver is
  the audio engine, not crypto.
- **Hardware RNG.** `omap_rng` is active (`48090000.rng` in
  `/sys/class/misc/hw_random/rng_current`). It feeds the kernel's entropy
  pool, which every key comes from.
- **NEON.** OpenSSL detects it (`OPENSSL_armcap=0x1`). Its Keccak (SHA-3/SHAKE)
  code has hand-written ARMv4/NEON paths. ML-KEM and ML-DSA spend much of their
  time in SHAKE.

## 2. What trixie ships

| Package | Version | Post-quantum support |
| --- | --- | --- |
| OpenSSL | 3.5.9 | ML-KEM-512/768/1024, ML-DSA-44/65/87, SLH-DSA, hybrid TLS groups `X25519MLKEM768` (the default), `SecP256r1MLKEM768`, `X448MLKEM1024` |
| OpenSSH | 10.0p2 | `mlkem768x25519-sha256` is first in the default key-exchange order. `sntrup761x25519-sha512` is second. |

Any ssh connection to a server running OpenSSH 9.9 or newer is already
hybrid post-quantum. Host keys and web certificates are still classical, so
signatures aren't post-quantum yet. That matters less: an attacker who records
traffic now can decrypt it later only by breaking the key exchange.

## 3. Cost on the A15

### 3.1 OpenSSL (`openssl speed`, mean)

Key exchange, `ondemand` governor:

| Operation | Time |
| --- | ---: |
| ML-KEM-768 keygen | 0.40 ms |
| ML-KEM-768 encaps | 0.24 ms |
| ML-KEM-768 decaps | 0.38 ms |
| X25519 one op | 0.51 ms |

Signatures, `performance` governor (1.5 GHz):

| Algorithm | Keygen | Sign | Verify |
| --- | ---: | ---: | ---: |
| ML-DSA-44 | 0.79 ms | 3.5 ms | 0.80 ms |
| ML-DSA-65 | 1.59 ms | 6.8 ms | 1.55 ms |
| ML-DSA-87 | 2.26 ms | 6.8 ms | 2.35 ms |

The Ed25519 run was taken under `ondemand`, so it isn't directly comparable.
It gave 0.2 ms to sign and 0.6 ms to verify.

A full ML-KEM-768 exchange costs about as much as X25519, and the handshake
pays it once per connection. OpenSSL's ML-DSA-65 run gave 5.8 ms to sign under
`ondemand` and 6.8 ms under `performance`. A difference of that size between
runs is normal for `openssl speed`, so read these figures to about ±20%.

### 3.2 pq-crystals Dilithium reference code

Upstream: `github.com/pq-crystals/dilithium`, commit `d35ba3f` (FIPS 204 API
with context strings). Only `ref/` runs on ARM; `avx2/` is x86-only. The
upstream `make speed` targets don't build on ARM because `test/cpucycles.h` is
x86 `rdtsc`/`rdpmc` assembly. The timings below come from a small
`clock_gettime` harness (§5).

Built natively on the Pyra with Debian's gcc 14.2 at `-O3 -fomit-frame-pointer
-mcpu=cortex-a15 -mfpu=neon-vfpv4`, `performance` governor (1.5 GHz). The
times are medians of 300 rounds with a 59-byte message:

| Level | Keygen | Sign (median / worst) | Verify | pk / sk / sig bytes |
| --- | ---: | ---: | ---: | --- |
| Dilithium2 (ML-DSA-44) | 0.59 ms | 1.6 / 7.9 ms | 0.62 ms | 1312 / 2560 / 2420 |
| Dilithium3 (ML-DSA-65) | 1.06 ms | 2.8 / 11.6 ms | 1.03 ms | 1952 / 4032 / 3309 |
| Dilithium5 (ML-DSA-87) | 1.74 ms | 3.5 / 18.1 ms | 1.75 ms | 2592 / 4896 / 4627 |

Signing time varies by design: Dilithium retries until it gets a valid
signature, so the worst case is several times the median.

**Correctness.** `test/test_dilithium{2,3,5}` (10,000 rounds of keygen, sign
and verify, plus rejection of a corrupted signature each round) passed at all
three levels. The levels took 46 s, 80 s and 119 s. The
`test/test_vectors{2,3,5}` output from the Pyra is byte-identical to an x86-64
build of the same commit:

| Level | sha256 of `test_vectors` output |
| --- | --- |
| 2 | `5f0d135c0f7fd43f3fb9727265fcd6ec3651eb8c67c04ea5f3d8dfa1d99740d2` |
| 3 | `14bf84918ee90e7afbd580191d3eb890d4557e0900b1145e39a8399ef7dd3fba` |
| 5 | `759a3ba35210c7e27ff90a7ce5e399295533b82ef125e6ec98af158e00268e44` |

**Against OpenSSL.** For ML-DSA-65, the reference code signs in 2.8 ms (median)
and OpenSSL in 6.8 ms (mean). Part of that gap is mean against median, but
the reference code still comes out faster. Keygen and verify are close.

Test conditions: release card, kernel `5.6.19-m4-kbdled-sched`, `pyra-undervolt`
enabled, 2026-12-19.

## 4. Which to use

Use OpenSSL for anything that protects real data. The reference code is
correct and fast, but:

- It's research code. It has no stable key file format, no certificate or CMS
  support, and no maintained security updates.
- Nobody has checked that gcc's 32-bit ARM output keeps it constant-time
  (resistant to timing side channels).
- OpenSSL is already installed and patched through Debian, and it costs
  single-digit milliseconds per signature:

      openssl genpkey -algorithm ML-DSA-65 -out key.pem
      openssl pkey -in key.pem -pubout -out pub.pem
      openssl pkeyutl -sign -rawin -inkey key.pem -in msg -out msg.sig
      openssl pkeyutl -verify -rawin -pubin -inkey pub.pem -in msg -sigfile msg.sig

The reference code is good for learning, for test vectors, and as a base for
optimization work. Its time goes into the NTT polynomial arithmetic, which is a
good fit for NEON. No NEON port was attempted.

## 5. Reproducing

Copy `ref/` to the Pyra (`scp -r ref pyra@<address>:/tmp/dil/`) and run
`make` there for the tests. Native gcc builds it in well under a minute, so
there's no need to cross-compile. For the timings, build the harness below
once per level:

    gcc -O3 -fomit-frame-pointer -mcpu=cortex-a15 -mfpu=neon-vfpv4 \
      -DDILITHIUM_MODE=3 -I. -o bench3 bench.c sign.c packing.c polyvec.c \
      poly.c ntt.c reduce.c rounding.c fips202.c symmetric-shake.c randombytes.c

`bench.c`:

```c
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include "api.h"
#include "sign.h"
#include "randombytes.h"
#define NRUN 300
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
static int cmp(const void*a,const void*b){double x=*(double*)a,y=*(double*)b;return (x>y)-(x<y);}
static double med(double*v){qsort(v,NRUN,sizeof*v,cmp);return v[NRUN/2];}
int main(void){
  static uint8_t pk[CRYPTO_PUBLICKEYBYTES],sk[CRYPTO_SECRETKEYBYTES],sig[CRYPTO_BYTES],m[59];
  size_t sl; double k[NRUN],s[NRUN],v[NRUN],t; int i;
  for(i=0;i<NRUN;i++){randombytes(m,59);
    t=now();crypto_sign_keypair(pk,sk);k[i]=now()-t;
    t=now();crypto_sign_signature(sig,&sl,m,59,NULL,0,sk);s[i]=now()-t;
    t=now();if(crypto_sign_verify(sig,sl,m,59,NULL,0,pk)){puts("VERIFY FAIL");return 1;}v[i]=now()-t;}
  double smax=s[0];for(i=1;i<NRUN;i++)if(s[i]>smax)smax=s[i];
  printf("%-12s keygen %.2f ms  sign %.2f ms (max %.1f)  verify %.2f ms\n",CRYPTO_ALGNAME,med(k),med(s),smax,med(v));
  return 0;}
```

The Dilithium timings were taken under the `performance` governor. Set it
before timing, then put it back:

    echo performance | sudo tee /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
    echo ondemand    | sudo tee /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
