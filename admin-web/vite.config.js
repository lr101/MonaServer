import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';

export default defineConfig({
  plugins: [react()],
  server: {
    // The Go admin listener. The Host header must stay the browser's own, or
    // the server treats every change as coming from another website.
    proxy: { '/api/v3/admin': { target: process.env.ADMIN_API ?? 'http://127.0.0.1:8090', changeOrigin: false } },
  },
});
