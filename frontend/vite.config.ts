import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Relative base: the built site works at any GitHub Pages path (/<repo>/) and from a local file server.
export default defineConfig({
  base: "./",
  plugins: [react()],
});
