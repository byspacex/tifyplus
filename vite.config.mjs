import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';

export default defineConfig({
  build: {
    rolldownOptions: {
      input: {
        home: fileURLToPath(new URL('./index.html', import.meta.url)),
        themes: fileURLToPath(new URL('./themes/index.html', import.meta.url))
      }
    }
  }
});
