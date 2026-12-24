import { defineConfig } from 'vite';
export default defineConfig({
  base: './',
  server: { host: true },
  // (boot.ts awaits the page it picks; every browser this is for has top-level await)
  build: { target: 'es2022', rollupOptions: { input: { main: 'index.html' } } },
});
