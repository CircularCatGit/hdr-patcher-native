# \# HDR Patcher Native (Windows / NVIDIA NVENC)

# 

# A native Windows desktop app that transforms \*\*BT.709 SDR\*\* videos into \*\*10-bit HEVC Main 10 HDR10-compatible\*\* (`BT.2020` / `SMPTE ST 2084 PQ`) videos in seconds using \*\*NVIDIA NVENC\*\* hardware acceleration.

# 

# Based on the original web interface by \[spiritwtf/hdrmethod](https://github.com/spiritwtf/hdrmethod), rebuilt as a native Electron desktop application to bypass browser WebAssembly memory limits and CPU bottlenecks.

# 

# \---

# 

# \## Features

# 

# \- \*\*Hardware-Accelerated HDR10 Encoding:\*\* Uses native FFmpeg with `hevc\_nvenc` (`Main 10` profile) on NVIDIA GPUs to convert clips in seconds instead of minutes.

# \- \*\*Accurate Color Pipeline:\*\* Maps BT.709 SDR input through 16-bit linear light (`zscale`) into 10-bit BT.2020 / SMPTE ST 2084 (PQ) with proper MP4 `colr` atom and HEVC VUI HDR10 metadata signaling.

# \- \*\*Adjustable Peak Brightness:\*\* Customizable HDR intensity slider (`100` to `1000` nits).

# \- \*\*Interactive Before / After Preview:\*\* Side-by-side wipe comparison slider and synced video playback.

# \- \*\*No Browser File Size Limits:\*\* Reads and writes directly from your local drive with zero 512 MiB browser RAM caps.

# 

# \---

# 

# \## Requirements

# 

# \- \*\*OS:\*\* Windows 10 or Windows 11 (64-bit)

# \- \*\*GPU:\*\* NVIDIA GPU with 10-bit HEVC NVENC support (GTX 10-series, RTX 20/30/40/50-series, or newer)

# \- \*\*FFmpeg:\*\* Installed and available in your Windows `PATH`

# 

# \### Installing FFmpeg (One-Time)

# Open Windows Terminal or Command Prompt and run:

# ```powershell

# winget install Gyan.FFmpeg

# ```

# \*(Restart your terminal or app after installing so Windows detects `ffmpeg` and `ffprobe`.)\*

# 

# \---

# 

# \## Quick Start (Pre-Built Release)

# 

# 1\. Download the latest \*\*`HDR-Patcher-v1.0.0-win64.zip`\*\* from the \[Releases](../../releases) page.

# 2\. Extract the entire ZIP folder to a location on your PC (for example, `C:\\Apps\\HDR Patcher`).

# 3\. Double-click \*\*`HDR Patcher.exe`\*\* to launch.

# 4\. Drag and drop an SDR video (`.mp4`, `.mov`, `.mkv`, etc.), adjust the HDR intensity slider, and click \*\*Convert\*\*.

# 

# > \*\*Note:\*\* Keep `HDR Patcher.exe` inside its extracted folder alongside its supporting `.dll` and `resources` files.

# 

# \---

# 

# \## Running \& Building from Source

# 

# \### Prerequisites

# \- \[Node.js](https://nodejs.org) (v18 or newer)

# \- FFmpeg in `PATH`

# 

# \### Install \& Run Locally

# ```cmd

# git clone https://github.com/CircularCatGit/hdr-patcher-native

# cd hdr-patcher-native

# npm install

# npm start

# ```

# 

# \### Package into a Windows `.exe`

# ```cmd

# npm install @electron/packager --save-dev

# npx @electron/packager . "HDR Patcher" --platform=win32 --arch=x64 --out=dist --overwrite --ignore="^/dist"

# ```

# The compiled executable will be generated inside `dist\\HDR Patcher-win32-x64\\`.

# 

# \---

# 

# \## How It Works

# 

# 1\. \*\*Inspection (`ffprobe`):\*\* Reads stream resolution, frame rate, audio tracks, and existing color primaries/transfer characteristics.

# 2\. \*\*Color Space \& Tone Mapping (`zscale`):\*\* Converts BT.709 SDR frames to 16-bit linear RGB (`gbrp16le`) at a 100-nit reference white, then maps into BT.2020 primaries and SMPTE ST 2084 (PQ) transfer curves scaled to your chosen target peak luminance (`100–1000` nits).

# 3\. \*\*Hardware Encoding (`hevc\_nvenc`):\*\* Encodes to 10-bit `yuv420p10le` HEVC Main 10 (`hvc1` tag) and injects explicit HDR10 VUI metadata (`colour\_primaries=9`, `transfer\_characteristics=16`, `matrix\_coefficients=9`) plus MP4 `+write\_colr` atoms so phones, TVs, and HDR players automatically trigger HDR peak brightness.

# 

# \---

# 

# \## Credits \& License

# 

# \- Original web UI and color conversion pipeline: \[spiritwtf/hdrmethod](https://github.com)

# \- Native Electron wrapper \& NVIDIA NVENC pipeline integration.



