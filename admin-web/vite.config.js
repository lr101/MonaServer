import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';

export default defineConfig({
  plugins: [react()],
  server: {
    // External: Go's CrossOriginProtection compares Origin with Host, so the proxy must keep the browser's Host header.
    proxy: { '/api/v3/admin': { target: process.env.ADMIN_API ?? 'http://127.0.0.1:8090', changeOrigin: false } },
  },
});
