const { app, BrowserWindow, ipcMain, dialog, shell } = require('electron');
const path = require('path');
const fs = require('fs');
const os = require('os');
const { pathToFileURL } = require('url');
const { spawn } = require('child_process');

app.commandLine.appendSwitch('disable-gpu-shader-disk-cache');

let activeProcess = null;
let mainWindow = null;

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1120,
    height: 880,
    backgroundColor: '#0e0e11',
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
      webSecurity: false
    }
  });

  mainWindow.loadFile('index.html');

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    shell.openExternal(url);
    return { action: 'deny' };
  });
}

app.whenReady().then(createWindow);

app.on('window-all-closed', () => {
  if (activeProcess) activeProcess.kill('SIGKILL');
  app.quit();
});

ipcMain.handle('pick-video-file', async () => {
  const result = await dialog.showOpenDialog(mainWindow, {
    title: 'Select a Video File',
    properties: ['openFile'],
    filters: [
      { name: 'Videos', extensions: ['mp4', 'mkv', 'mov', 'webm', 'avi', 'm4v', 'ts'] },
      { name: 'All Files', extensions: ['*'] }
    ]
  });
  if (result.canceled || !result.filePaths.length) return null;
  const filePath = result.filePaths[0];
  const stats = fs.statSync(filePath);
  return {
    filePath,
    fileUrl: pathToFileURL(filePath).href,
    name: path.basename(filePath),
    size: stats.size
  };
});

ipcMain.handle('probe-video', async (_, filePath) => {
  return new Promise((resolve, reject) => {
    const args = [
      '-v', 'quiet',
      '-print_format', 'json',
      '-show_format',
      '-show_streams',
      filePath
    ];

    const proc = spawn('ffprobe', args);
    let stdout = '';
    let stderr = '';

    proc.stdout.on('data', (d) => (stdout += d.toString()));
    proc.stderr.on('data', (d) => (stderr += d.toString()));

    proc.on('error', (err) => {
      reject(new Error('Could not start ffprobe: ' + err.message));
    });

    proc.on('close', (code) => {
      if (code !== 0) return reject(new Error('FFprobe failed: ' + (stderr || 'Unsupported file')));
      try {
        resolve(JSON.parse(stdout));
      } catch (e) {
        reject(new Error('Failed to parse video metadata.'));
      }
    });
  });
});

ipcMain.handle('convert-hdr', async (event, { inputPath, intensity, forceColorMetadata, durationSec }) => {
  const tempOut = path.join(os.tmpdir(), 'hdr_patcher_' + Date.now() + '.mp4');
  const strength = Math.min(100, Math.max(0, Number(intensity) || 50)) / 100;
  const peakNits = Math.round(100 + 900 * strength);

  const vf = [
    'zscale=primariesin=bt709:transferin=bt709:matrixin=bt709:transfer=linear:matrix=gbr:npl=100',
    'format=gbrp16le',
    'zscale=primaries=bt2020:transfer=smpte2084:matrix=bt2020nc:range=limited:npl=' + peakNits,
    'format=yuv420p10le'
  ].join(',');

  const args = [
    '-y',
    '-i', inputPath,
    '-map', '0:v:0',
    '-map', '0:a?',
    '-map_metadata', '0',
    '-map_chapters', '0',
    '-vf', vf,
    '-c:v', 'hevc_nvenc',
    '-preset', 'p6',
    '-rc', 'vbr',
    '-cq', '18',
    '-b:v', '0',
    '-profile:v', 'main10',
    '-pix_fmt', 'yuv420p10le',
    '-color_primaries', 'bt2020',
    '-color_trc', 'smpte2084',
    '-colorspace', 'bt2020nc',
    '-color_range', 'tv',
    '-bsf:v', 'hevc_metadata=colour_primaries=9:transfer_characteristics=16:matrix_coefficients=9',
    '-tag:v', 'hvc1',
    '-c:a', 'aac',
    '-b:a', '192k',
    '-movflags', '+faststart+write_colr',
    tempOut
  ];

  return new Promise((resolve, reject) => {
    const proc = spawn('ffmpeg', args);
    activeProcess = proc;
    let stderrTail = '';

    proc.stderr.on('data', (chunk) => {
      const text = chunk.toString();
      stderrTail = (stderrTail + text).slice(-2000);

      const match = text.match(/time=(\d+):(\d+):(\d+\.\d+)/);
      if (match && durationSec > 0) {
        const currentSec = Number(match[1]) * 3600 + Number(match[2]) * 60 + Number(match[3]);
        const ratio = Math.max(0, Math.min(1, currentSec / durationSec));
        event.sender.send('hdr-progress', { ratio });
      }
    });

    proc.on('error', (err) => {
      activeProcess = null;
      reject(new Error('FFmpeg failed to launch: ' + err.message));
    });

    proc.on('close', (code) => {
      activeProcess = null;
      if (code === 0 && fs.existsSync(tempOut)) {
        const stats = fs.statSync(tempOut);
        resolve({
          outputPath: tempOut,
          outputUrl: pathToFileURL(tempOut).href,
          byteLength: stats.size
        });
      } else {
        reject(new Error('NVENC encoding failed (code ' + code + '). Details: ' + stderrTail.slice(-300)));
      }
    });
  });
});

ipcMain.handle('cancel-hdr', async () => {
  if (activeProcess) {
    activeProcess.kill('SIGKILL');
    activeProcess = null;
  }
});

ipcMain.handle('delete-temp', async (_, filePath) => {
  if (filePath && fs.existsSync(filePath)) {
    try { fs.unlinkSync(filePath); } catch {}
  }
});
