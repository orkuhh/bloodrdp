<div align="center">

<img src="docs/assets/bloodrdp.svg" alt="BloodRDP" width="380">

**A stupidly fast RDP client library written in Blood.**

[Get started](#get-started) · [Examples](#examples) · [Testing](#testing) · [Benchmarks](#benchmarks) · [Packages](#packages)

</div>

> [!WARNING]
> **BloodRDP is early pre-alpha and built on [Blood](https://github.com/anomalyco/blood) `v0.0.19`, with no backward compatibility before 1.0.**
> The cryptography, NTLMv2/CredSSP, and TLS implementations are unaudited. **Do not use them in production.**

BloodRDP is a Remote Desktop Protocol client library written in Blood. It implements the full RDP stack from TPKT, TLS/NLA, and MCS through RemoteFX, ClearCodec, and EGFX across 22 native packages with no C or assembly dependencies.

- **Portable SIMD codecs.** Pixel format conversion, YCoCg/YCbCr transforms, RDP6 planar deltas, and RemoteFX/Progressive inverse DWTs use Blood's `std.simd`, verified bit-for-bit against scalar reference implementations. No hand-written assembly.
- **Zero-allocation hot paths.** Frame decoders, MPPC/ZGFX bulk decompressors, and Fast-Path input encoders reuse caller-owned buffers and pass `@budget(max_heap_allocs: 0)` tests in steady state.
- **Easy to test.** Network I/O, certificate verification, clocks, and randomness are Blood services (`wire.Transport`, `wire.CertVerifier`, `std.sys.Clock`, `std.sys.Random`), so handshakes and channel sessions run deterministically in memory without sockets.
  - **Formal models, fuzzing, and differential checks.** Stateful security boundaries (`auth.NtlmSecurity`, `drdynvc.ChannelTable`, `licensing.State`) are verified with exhaustive `verify.Model` + `Spec.conform` + fail-first `verify.breaks` mutation gates, decoders are checked against scalar references with `verify.compare` and coverage-guided `@tag("fuzz", "vm")` VM fuzz roots, and the viewer GPU pipeline is tested headlessly via `ui.Window.headless`.
- **Strict protocol security.** TLS 1.2 and 1.3 with RFC 8446 downgrade-sentinel checks, NTLMv2 + CredSSP v6 with RFC 5929 channel bindings, constant-time MAC verification, fail-closed NTLM receive poisoning, bounded dynamic channel maps, and volatile zeroization of secrets.
- **Modern RDP features.** Fast-Path output and input, MPPC 8K/64K and ZGFX bulk compression, RLE, Planar, NSCodec, ClearCodec, RemoteFX (RLGR1/RLGR3), Progressive RFX, MS-RDPEGFX (including AVC420/AVC444 demux), MS-RDPEDISP display resize, RDPSND audio, MS-RDPELE licensing, and Network Auto-Detect.

## Get started

Install [Blood](https://github.com/anomalyco/blood) `v0.0.19`, then clone and test BloodRDP:

```sh
git clone https://github.com/orkuhh/bloodrdp && cd bloodrdp
blood test
blood build viewer.main -o ./bloodrdp
./bloodrdp
```

Or connect directly from the terminal (or capture a headless frame to PPM):

```sh
./bloodrdp --host 127.0.0.1 --user alice --password secret --connect
./bloodrdp --host 127.0.0.1 --user alice --password secret --screenshot frame.ppm
```

| Platform | Needs |
|---|---|
| macOS 15+ on Apple Silicon | Blood `v0.0.19`, Xcode Command Line Tools |
| Linux x86-64 | Blood `v0.0.19`, glibc 2.27+, Clang 16+ |
| Linux arm64 | Blood `v0.0.19`, glibc 2.27+, Clang 16+ |
| Windows 10/11 x86-64 | Experimental (see [Blood](https://github.com/anomalyco/blood)) |

To build for older CPUs, set `BLOOD_CPU=generic`.

## Examples

### Connect and stream events

`rdp.Client` manages the handshake, TLS/NLA upgrade, licensing, capability exchange, and virtual channels behind a single event loop. See [`examples/connect/src/main.blood`](examples/connect/src/main.blood) for the complete CLI.

```rust
let config = rdp.ClientConfig.new("127.0.0.1:3389", "alice", "secret", 1280, 720, 32)
    .with_use_nla(true)
    .with_display_control(true)
    .with_graphics(true)
    .with_audio(true)

let conn = rdp.TcpConn.connect("127.0.0.1:3389", 10_000)?

provide { wire.Transport.Tcp(move conn), wire.CertVerifier.RejectAll, std.Log.Null } {
    let client = rdp.Client.new(move config)
    defer rdp.Client.close(move client)

    client.connect()?
    match client.next_event()? {
        .DisplayUpdate(data) => {
            // Fast-Path or slow-path display update
        }
        .GraphicsData(pdus) => {
            // Parse EGFX PDUs with rdpegfx.next_pdu, then return the buffer to the pool.
            client.recycle_graphics_buf(move pdus)
        }
        .AudioWave { data, timestamp, .. } => {
            // RDPSND audio payload
        }
        _ => ()
    }
}
```

### Test a protocol exchange without sockets

`provide` swaps `wire.Transport` for an in-memory pipe so protocol state machines and downgrade checks run deterministically in unit tests.

```rust
test "connection initiation rejects plaintext downgrade" {
    provide { std.sys.Clock.Fixed, std.sys.Random.Fixed, std.sys.TlsRoots.Empty, std.Log.Null, wire.CertVerifier.RejectAll } {
        let pipe = Shared.new(Mutex.new(wire.MemPipe.from_rx(plaintext_confirm_pdu)))
        provide { wire.Transport.Memory(move pipe) } {
            let client = rdp.Client.new(rdp.ClientConfig.new("example.com", "alice", "pw", 800, 600, 32))
            defer rdp.Client.close(move client)
            assert (try client.connection_initiation()) is .Err(.ProtocolDowngrade { .. })
        }
    }
}
```

### Decode frames with zero steady-state allocations

Stateful decoders reuse internal caches and scratch buffers across frames. `@budget(max_heap_allocs: 0)` enforces zero heap allocations in tests.

```rust
@budget(max_heap_allocs: 0)
fn decode_frame(
    mut dec: codec_clear.Decoder,
    mut rgba: [u8],
    stride: u64,
    packet: [u8],
    width: u64,
    height: u64,
) fails { codec_clear.Error } {
    dec.decompress_into(mut rgba, stride, packet, width, height)
}
```

## Testing

BloodRDP runs 272 tests across unit suites, exhaustive `verify.Model` state-machine proofs with fail-first `verify.breaks` mutation gates, `verify.compare` SIMD-vs-scalar differential checks, headless `pkg/ui` GPU frame tests, `@budget(max_heap_allocs: 0)` allocation budgets, and 9 coverage-guided `@tag("fuzz", "vm")` parser/decoder fuzz roots.

```sh
# Default suite (dev native + VM fuzz roots) and lint gate
blood test
blood check && blood lint pkg/ examples/ apps/

# Native release (-O3), guard pages, and Clang sanitizers
blood test --release --skip-tag vm
blood test --guard=underflow --skip-tag vm
blood test --release --ubsan --skip-tag vm
blood test --release --asan --skip-tag vm

# Runtime memory scrubbing on crypto, TLS, and licensing suites
BLOOD_RT_SCRUB=1 BLOOD_RT_NOCACHE=1 BLOOD_NO_VERDICT_CACHE=1 blood test pkg/auth pkg/tls_rdp pkg/licensing

# Coverage-guided VM fuzzing and multi-seed SIMD differential sweeps
blood test --tag fuzz --engine vm --fuzz 50
blood test -k 'verify.compare SIMD pixel' --seeds 0:16
```

## Benchmarks

Measured on Apple M1 (`darwin/arm64`) using `blood bench --samples 3` (`-O3`, overflow checks enabled, portable `std.simd`) against the Go [`gordp`](https://github.com/orkuhh/gordp) implementation using hand-written `arm64` NEON assembly.

| Benchmark | Go (`arm64` NEON `.s`) | Blood (`std.simd`) | Blood throughput | Speedup |
|---|---:|---:|---:|---:|
| ZGFX Multipart (1 MiB) | 394 µs | 44.6 µs | 23.3 GB/s | **8.83×** |
| ZGFX Small Typing (2 KiB) | 649 ns | 88.9 ns | 23.0 GB/s | **7.30×** |
| ZGFX Ring Wraparound (3 MiB) | 1,215 µs | 180.6 µs | 17.0 GB/s | **6.73×** |
| ClearCodec Glyph Store | 2.05 µs | 531.5 ns | 15.4 GB/s | **3.86×** |
| RDP SendChannel (16 KiB) | 669 ns | 253.9 ns | 64.5 GB/s | **2.63×** |
| ZGFX Raw (64 KiB) | 4.60 µs | 2.07 µs | 31.3 GB/s | **2.22×** |
| ClearCodec Residual (1080p) | 12.92 µs | 6.14 µs | 42.7 GB/s | **2.10×** |
| RDP Fast-Path Input Send | 22.3 ns | 10.9 ns | 2.01 GB/s | **2.04×** |
| ClearCodec RLEX | 10.87 µs | 6.43 µs | 40.8 GB/s | **1.69×** |
| RDP SendGraphicsFrameAck | 77.2 ns | 54.1 ns | 370 MB/s | **1.43×** |
| ClearCodec RLEX Short Runs | 51.22 µs | 37.3 µs | 3.51 GB/s | **1.37×** |
| ClearCodec RAW Subcodec | 4.59 µs | 3.77 µs | 34.7 GB/s | **1.22×** |
| ProcessBitmapInto (24bpp RLE) | 61.0 µs | 50.7 µs | 5.17 GB/s | **1.20×** |
| Palette8 -> RGBA (1080p) | 603.8 µs | 517 µs | 16.0 GB/s | **1.17×** |
| RFX RLGR3 Dense | 9.38 µs | 8.20 µs | 1.00 GB/s | **1.14×** |
| ClearCodec Composite IDE (1080p) | 45.2 µs | 41.2 µs | 7.95 GB/s | **1.10×** |
| RLE16 (256×256) | 43.7 µs | 39.8 µs | 3.29 GB/s | **1.10×** |
| RFX Dequantize (64×64) | 238.2 ns | 222.2 ns | 36.9 GB/s | **1.07×** |
| Progressive Extrapolated IDWT | 2,634 ns | 2,454 ns | 3.34 GB/s | **1.07×** |
| NSCodec 4:4:4 (1080p) | 2,273 µs | 2,216 µs | 3.74 GB/s | **1.03×** |
| NSCodec 4:2:0 (1080p) | 1,358 µs | 1,329 µs | 6.24 GB/s | **1.02×** |
| MPPC UI-like (60 KiB) | 19.6 µs | 19.8 µs | 3.03 GB/s | 0.99× |
| BGRA32 -> RGBA (1080p) | 196.1 µs | 194.8 µs | 42.6 GB/s | 1.01× |
| RGB565 -> RGBA (1080p) | 327.5 µs | 359.0 µs | 23.1 GB/s | 0.91× |
| RFX Inverse DWT (64×64) | 638.7 ns | 773.1 ns | 10.6 GB/s | 0.83× |
| RFX YCbCr -> RGBA (64×64) | 1,450 ns | 1,800 ns | 9.10 GB/s | 0.81× |

Run the 55-benchmark suite locally:

```sh
blood bench pkg/codec pkg/codec_clear pkg/codec_rfx pkg/codec_progressive pkg/codec_zgfx pkg/mppc pkg/rdp
```

## Packages

| Area | Packages |
|---|---|
| Client and transport | [`rdp`](pkg/rdp/), [`wire`](pkg/wire/), [`tls_rdp`](pkg/tls_rdp/) |
| Framing and PDUs | [`encoding`](pkg/encoding/), [`tpkt`](pkg/tpkt/), [`x224`](pkg/x224/), [`gcc`](pkg/gcc/), [`mcs`](pkg/mcs/), [`pdu`](pkg/pdu/), [`fastpath`](pkg/fastpath/) |
| Security and licensing | [`auth`](pkg/auth/), [`licensing`](pkg/licensing/) |
| Bulk compression | [`mppc`](pkg/mppc/), [`codec_zgfx`](pkg/codec_zgfx/) |
| Graphics codecs | [`codec`](pkg/codec/), [`codec_clear`](pkg/codec_clear/), [`codec_rfx`](pkg/codec_rfx/), [`codec_progressive`](pkg/codec_progressive/) |
| Virtual channels | [`drdynvc`](pkg/drdynvc/), [`rdpegfx`](pkg/rdpegfx/), [`rdpedisp`](pkg/rdpedisp/), [`audio`](pkg/audio/) |

## Repository

| Directory | Contents |
|---|---|
| [`apps/viewer/`](apps/viewer/) | Single-binary native GPU RDP desktop viewer (`bloodrdp`) |
| [`pkg/`](pkg/) | 22 Blood packages covering the RDP protocol stack |
| [`examples/connect/`](examples/connect/) | Minimal headless RDP CLI client (`bloodrdp-connect`) |
| [`workspace.blood`](workspace.blood) | Workspace manifest |
| [`package.lock`](package.lock) | Locked Blood toolchain dependencies |

## Issues and license

Bug reports and ideas are welcome in [issues](https://github.com/orkuhh/bloodrdp/issues).

BloodRDP is [MIT licensed](LICENSE). Protocol structure and reference vectors build on [gordp](https://github.com/orkuhh/gordp), [FreeRDP](https://github.com/FreeRDP/FreeRDP), and Microsoft's MS-RDP specifications.
