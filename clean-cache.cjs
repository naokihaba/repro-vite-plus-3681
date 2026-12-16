const { existsSync, rmSync } = require("node:fs");

const cacheDir = "node_modules/.vite/task-cache";

console.log(`cache dir exists during run: ${existsSync(cacheDir)}`);
try {
  rmSync(cacheDir, { recursive: true, force: true });
  console.log("rmSync: ok");
} catch (error) {
  // Windows refuses to delete a directory that contains an open file.
  console.log(`rmSync failed: ${error.code} ${error.message}`);
  process.exitCode = 1;
}
