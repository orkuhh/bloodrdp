<div align="center">

<img src="docs/assets/bloodrdp.svg" alt="BloodRDP" width="380">

**A stupidly fast RDP client library written in Blood.**

[Get started](#get-started) · [Examples](#examples) · [Testing](#testing) · [Benchmarks](#benchmarks) · [Packages](#packages)

</div>

> [!WARNING]
> **BloodRDP is early pre-alpha and targets [Blood v0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30). APIs can change before 1.0.**
> The cryptography, NTLMv2/CredSSP, and TLS implementations are unaudited. **Do not use them in production.**

BloodRDP is a Remote Desktop Protocol client library and native desktop viewer. Its 22 protocol packages are written in Blood. The viewer uses Blood's native `ui` bindings for windows, input and rendering.

- **Portable SIMD codecs.** Pixel format conversion, YCoCg/YCbCr transforms, RDP6 planar deltas, and RemoteFX/Progressive inverse DWTs use Blood's `std.simd`, verified bit-for-bit against scalar reference implementations. No hand-written assembly.
- **Zero-allocation hot paths.** Frame decoders, MPPC/ZGFX bulk decompressors, and Fast-Path input encoders reuse caller-owned buffers and pass `@budget(max_heap_allocs: 0)` tests in steady state.
- **Easy to test.** Network I/O, certificate verification, clocks, and randomness are Blood services (`wire.Transport`, `wire.CertVerifier`, `std.sys.Clock`, `std.sys.Random`), so handshakes and channel sessions run deterministically in memory without sockets.
- **Formal models, fuzzing, and differential checks.** Stateful security boundaries (`auth.NtlmSecurity`, `drdynvc.ChannelTable`, `licensing.State`) are verified with exhaustive `verify.Model` + `Spec.conform` + fail-first `verify.breaks` mutation gates, decoders are checked against scalar references with `verify.compare` and coverage-guided `@tag("fuzz", "vm")` VM fuzz roots, and the viewer GPU pipeline is tested headlessly via `ui.Window.headless`.
- **Strict protocol security.** TLS 1.2 and 1.3 with RFC 8446 downgrade-sentinel checks, NTLMv2 + CredSSP v6 with RFC 5929 channel bindings, constant-time MAC verification, fail-closed NTLM receive poisoning, bounded dynamic channel maps, and volatile zeroization of secrets.
- **Modern RDP features.** Fast-Path output and input, MPPC 8K/64K and ZGFX bulk compression, RLE, Planar, NSCodec, ClearCodec, RemoteFX (RLGR1/RLGR3), Progressive RFX, MS-RDPEGFX (including AVC420/AVC444 demux), MS-RDPEDISP display resize, RDPSND audio, MS-RDPELE licensing, and Network Auto-Detect.

## Get started

Install [Blood v0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30) and the tools for your platform. The [workspace](workspace.blood) pins the compiler version and the [lockfile](package.lock) pins all 12 dependencies.

In an existing checkout, run `blood version` to confirm the workspace selects 0.0.30, then run `blood pkg fetch`. If Windows still selects an older compiler, rerun the [Blood installer](https://github.com/anomalyco/blood/blob/v0.0.30/docs/windows-bootstrap.md#install-it) with `-Version 0.0.30`.

```sh
git clone https://github.com/orkuhh/bloodrdp && cd bloodrdp
blood pkg fetch
blood --frozen test
blood --frozen build viewer.main --release -o ./bloodrdp
./bloodrdp
```

On Windows, use `blood --frozen build viewer.main --release -o .\bloodrdp.exe` and launch `.\bloodrdp.exe` from PowerShell. Once dependencies have been fetched, `--frozen` checks the lockfile and uses the local package cache.

Enter credentials in the connection form, or supply `RDP_PASSWORD` through your environment for a terminal session. A password passed with `--password` can appear in process listings and shell history.

```sh
./bloodrdp --host desktop.example.com --user alice --connect
./bloodrdp --host desktop.example.com --user alice --screenshot frame.ppm
```

| Platform | Needs |
|---|---|
| macOS 15+ on Apple Silicon | Apple Clang 17+ or upstream Clang 18+, with Xcode Command Line Tools 16.3+ for the viewer |
| Linux x86-64 or arm64 | glibc 2.27+ and Clang 16+ on x86-64 or Clang 18+ on arm64. Check the [compiler's CPU requirements](https://github.com/anomalyco/blood/blob/v0.0.30/README.md#get-started) and the desktop renderer requirements below. |
| Windows 10/11 x86-64 | Experimental. Use Clang 16+, `lld-link`, Visual Studio C++ Build Tools and a Windows SDK. See the [Windows guide](https://github.com/anomalyco/blood/blob/v0.0.30/docs/windows-bootstrap.md). |

The [Linux desktop renderer](https://github.com/anomalyco/blood/blob/v0.0.30/pkg/ui/README.md) needs Clang 19+, Vulkan, `wgpu-native` v29, and development packages for Wayland, XCB, xkbcommon, FreeType, HarfBuzz and Fontconfig. Headless UI tests and PPM capture work without a desktop renderer.

Set `BLOOD_CPU=generic` when building for older CPUs.

### Viewer behavior

- The form, command line and environment accept ports from 1 to 65535 and desktop dimensions from 1 to 8192 per side. Flags override `RDP_HOST`, `RDP_PORT`, `RDP_WIDTH` and `RDP_HEIGHT`. Run `bloodrdp --help` for the other options.
- The viewer enables TLS certificate checks and NLA by default. For a private CA, supply `--ca-file company-ca.pem` or set `RDP_CA_FILE`. The client uses only the supplied PEM anchors for that connection and retains native certificate distrust settings. The file limit is 4 MiB. The `--insecure` flag disables identity verification and conflicts with a CA file.
- The client negotiates Fast-Path or Slow-Path input on each activation. The viewer forwards Unicode text and IME commits when the server supports them. It falls back to US keyboard scancodes for printable ASCII. Losing focus releases held keys and mouse buttons.
- EGFX supports overlapping copies, a 4,096-slot bitmap cache limited to 16 MiB, and separate Progressive codec contexts. Offscreen surfaces share a 256 MiB budget. The viewer presents split frames on their matching end markers. It acknowledges completed EGFX frames immediately and combines screen updates into at most one full-desktop copy per 16 ms. The library demultiplexes AVC streams. The viewer does not decode H.264.
- With `--no-graphics`, a desktop wider than 4,096 pixels requests 24-bit RGB. This preserves all three color channels and avoids color errors with [xrdp 0.10.7’s classic bitmap encoder](https://github.com/neutrinolabs/xrdp/blob/v0.10.7/libxrdp/xrdp_bitmap32_compress.c#L415-L430). Other viewer sessions request 32 bits per pixel.
- A screenshot waits for pixels, then allows a 250 ms quiet interval for tiled updates. A continuously changing display gets up to two seconds to settle. The 1,024-event limit counts consecutive events without display progress. Decoded tiles and growing Fast-Path fragments reset that count. Use `--max-frames N` to wait for a specific frame count. A static desktop may never send a second frame.
- The viewer limits handshake reads to 30 seconds. A capture gets a fresh 30-second read deadline. Interactive sessions have a 30-second limit on completing a packet once reading starts and no idle timeout. TCP dialing, DNS resolution and writes are separate.

## Examples

### Connect and stream events

`rdp.Client` manages the handshake, TLS/NLA upgrade, licensing, capability exchange, and virtual channels behind a single event loop. See [`examples/connect/src/main.blood`](examples/connect/src/main.blood) for the complete CLI.

Use `client.next_event()` to wait for an event. In a polling loop, check `client.has_buffered_data()` before waiting for socket readiness, then call `client.read_event_once()`. A control packet can return `.None`, letting the loop service local input. Reading a complete packet or reactivating a session can block.

`rdp.TcpTransport` uses `std.sys.Net`, `std.sys.Poll` and `std.sys.Clock`, all supplied by `std.sys.Host`. The socket owner can call `conn.set_read_deadline(.Some(deadline_ns))` with an absolute monotonic timestamp. Pass `.None` to clear it. Use `conn.wait_readable_until(deadline_ns)` to check readiness without consuming data.

```rust
let config = rdp.ClientConfig.new("127.0.0.1:3389", "alice", "secret", 1280, 720, 32)
    .with_use_nla(true)
    .with_display_control(true)
    .with_graphics(true)
    .with_audio(true)

let conn = rdp.TcpConn.connect("127.0.0.1:3389", 10_000)?

provide { rdp.TcpTransport(move conn), wire.CertVerifier.RejectAll, std.Log.Null } {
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

For keyboard input, check `client.supports_unicode_input()` before calling `client.send_text(text)`. It batches UTF-8 text as paired UTF-16 key events and keeps each character in a single packet.

### Test a protocol exchange without sockets

`provide` swaps `wire.Transport` for an in-memory pipe so protocol state machines and downgrade checks run deterministically in unit tests.

```rust
test "connection initiation rejects plaintext downgrade" {
    provide { std.sys.Clock.Fixed, std.sys.Random.Fixed, std.sys.TlsRoots.Empty, std.Log.Null, wire.CertVerifier.RejectAll } {
        let plaintext_confirm_pdu: [u8] = [
            3, 0, 0, 19, 0x0E, 0xD0, 0, 0, 0, 0, 0, 2, 0, 8, 0, 0, 0, 0, 0,
        ]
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
    dec.decompress_into(mut rgba, stride, packet, width, height)?
}
```

## Testing

The default suite runs native tests and VM fuzz targets. It covers state machines, SIMD comparisons with scalar implementations, headless UI and input, protocol exchanges over in-memory transports, and steady-state heap allocation budgets.

```sh
# Default suite (dev native + VM fuzz roots) and lint gate
blood --frozen test
blood --frozen check && blood --frozen lint pkg/ examples/ apps/ tear_hunt/

# Native release (-O3), guard pages, and Clang sanitizers
blood test --release --skip-tag vm
blood test --guard=underflow --skip-tag vm
blood test --release --ubsan --skip-tag vm
blood test --release --asan --skip-tag vm
blood test --release --tsan --skip-tag vm

# Runtime memory scrubbing on crypto, TLS, and licensing suites
BLOOD_RT_SCRUB=1 BLOOD_RT_NOCACHE=1 BLOOD_NO_VERDICT_CACHE=1 blood test pkg/auth pkg/tls_rdp pkg/licensing

# Coverage-guided VM fuzzing and multi-seed SIMD differential sweeps
blood test --tag fuzz --engine vm --fuzz 500
blood test -k 'verify.compare SIMD pixel' --seeds 0:128
```

### Local interoperability check

With an isolated xrdp 0.10.7 login screen on loopback, set `RDP_PORT` to its listening port and `RDP_CA_FILE` to the issuing CA's PEM file. Use a server certificate valid for `127.0.0.1` and leave `RDP_PASSWORD` unset. This test server uses TLS without NLA. Capture the same static screen through the graphics pipeline and classic bitmap updates.

```sh
./bloodrdp --host 127.0.0.1 --user test --no-nla --screenshot gfx.ppm
./bloodrdp --host 127.0.0.1 --user test --no-nla --no-graphics --screenshot bitmap.ppm
cmp gfx.ppm bitmap.ppm
```

To check the native window, replace `--screenshot gfx.ppm` with `--connect`. The server login screen should appear without moving the mouse. Resize the window and check that the toolbar stays visible and clicks still reach the selected field. Disconnect and reconnect to verify the next session starts with a fresh display.

The [xrdp 0.9.24 licensing request](https://github.com/neutrinolabs/xrdp/blob/v0.9.24/libxrdp/xrdp_sec.c#L45-L163) fails the client's existing RSA key validation with `BadRsaKey`. The same test succeeded with xrdp 0.10.7.

## Benchmarks

The following historical results were measured on Apple M1 (`darwin/arm64`) before the Blood 0.0.24 upgrade, using `blood bench --samples 3` (`-O3`, overflow checks enabled, portable `std.simd`) against the Go [`gordp`](https://github.com/orkuhh/gordp) implementation using hand-written `arm64` NEON assembly.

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
| BGRA32 -> RGBA (1080p) | 196.1 µs | 194.8 µs | 42.6 GB/s | **1.01×** |
| MPPC UI-like (60 KiB) | 19.6 µs | 19.8 µs | 3.03 GB/s | 0.99× |
| RGB565 -> RGBA (1080p) | 327.5 µs | 359.0 µs | 23.1 GB/s | 0.91× |
| RFX Inverse DWT (64×64) | 638.7 ns | 773.1 ns | 10.6 GB/s | 0.83× |
| RFX YCbCr -> RGBA (64×64) | 1,450 ns | 1,800 ns | 9.10 GB/s | 0.81× |

Run the 56 benchmarks locally. The viewer benchmark measures a scrolling region on a 1080p surface, including the copy to the displayed framebuffer.

```sh
blood bench pkg/codec pkg/codec_clear pkg/codec_rfx pkg/codec_progressive pkg/codec_zgfx pkg/mppc pkg/rdp apps/viewer
blood bench apps/viewer --samples 9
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
| [`tear_hunt/`](tear_hunt/) | Tear v4 state-machine test host. The viewer exposes additional models through `--tear-host`. |
| [`workspace.blood`](workspace.blood) | Workspace manifest |
| [`package.lock`](package.lock) | Locked Blood toolchain dependencies |

## Issues and license

Bug reports and ideas are welcome in [issues](https://github.com/orkuhh/bloodrdp/issues).

BloodRDP is [MIT licensed](LICENSE). Protocol structure and reference vectors build on [gordp](https://github.com/orkuhh/gordp), [FreeRDP](https://github.com/FreeRDP/FreeRDP), and Microsoft's MS-RDP specifications.
