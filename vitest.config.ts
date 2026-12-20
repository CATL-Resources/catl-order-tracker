import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react-swc";
import path from "path";

export default defineConfig({
  plugins: [react()],
  test: {
    environment: "jsdom",
    globals: true,
    setupFiles: ["./src/test/setup.ts"],
    // supabase/functions/**/*.test.mjs: pure robot logic (DOC-1, 20 Dec 2026). Before this line those tests never ran.
    include: ["src/**/*.{test,spec}.{ts,tsx}", "supabase/functions/**/*.test.mjs"],
  },
  resolve: {
    alias: { "@": path.resolve(__dirname, "./src") },
  },
});
