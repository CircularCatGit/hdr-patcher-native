const { contextBridge, ipcRenderer, webUtils } = require('electron');

contextBridge.exposeInMainWorld('nativeHDR', {
  pickVideoFile: () => ipcRenderer.invoke('pick-video-file'),
  getDroppedFileInfo: (file) => {
    const filePath = webUtils.getPathForFile(file);
    const fileUrl = 'file:///' + filePath.replace(/\\/g, '/').replace(/^\/+/, '');
    return { filePath, fileUrl, name: file.name, size: file.size };
  },
  probeVideo: (filePath) => ipcRenderer.invoke('probe-video', filePath),
  convertHDR: (opts) => ipcRenderer.invoke('convert-hdr', opts),
  cancelHDR: () => ipcRenderer.invoke('cancel-hdr'),
  deleteTemp: (filePath) => ipcRenderer.invoke('delete-temp', filePath),
  onProgress: (cb) => {
    const listener = (_, data) => cb(data);
    ipcRenderer.on('hdr-progress', listener);
    return () => ipcRenderer.removeListener('hdr-progress', listener);
  }
});
