// Resolves the two workspace packages pi's agent core imports to local sources (no npm install needed).
const PI = process.env.PI_ROOT || "/data/projs/anet-ios/refs/pi";
const here = new URL(".", import.meta.url).href;
const map = {
  "@earendil-works/pi-ai": `${here}pi-ai-shim.mjs`,
  "@earendil-works/pi-schema": `file://${PI}/packages/schema/src/index.ts`,
  "@earendil-works/pi-schema/formats": `file://${PI}/packages/schema/src/formats/index.ts`,
};
export async function resolve(specifier, context, next) {
  if (map[specifier]) return { url: map[specifier], shortCircuit: true };
  return next(specifier, context);
}
