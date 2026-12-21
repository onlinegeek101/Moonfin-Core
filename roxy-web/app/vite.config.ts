import { defineConfig } from 'vite';

// Relative base, so the same build works at any path on the server
// (for example /Roxy/ next to Jellyfin) and inside the app's web UI mode.
export default defineConfig({
  base: './',
  build: {
    target: ['es2020', 'safari15', 'chrome87'],
    modulePreload: { polyfill: false },
    cssCodeSplit: false,
    reportCompressedSize: true,
    rollupOptions: {
      // osd.html: player controls drawn over the app's native player.
      input: { main: 'index.html', osd: 'osd.html' },
    },
  },
});
