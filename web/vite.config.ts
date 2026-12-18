import { defineConfig } from 'vite';
export default defineConfig({
  base: './',
  server: { host: true },
  build: { rollupOptions: { input: { main: 'index.html', arcade: 'arcade.html' } } },
});
