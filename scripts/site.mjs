/**
 * Where the site is deployed, for the scripts that default to it
 * (`npm run smoke`, `probe:turn`). One free Oracle Cloud VM serves both; see
 * deploy/README.md. Null until the box exists: the scripts then ask for an
 * address instead of probing a dead one.
 */
export const PROD_URL = null;
export const DEV_URL = null;

/** `explicit`, else `fallback`, else exit with a usage line. */
export function siteOrExit(explicit, fallback, script) {
  const site = explicit ?? fallback;
  if (!site) {
    console.error(`usage: ${script} <site-url>  (no default yet: set it in scripts/site.mjs)`);
    process.exit(2);
  }
  return site;
}
