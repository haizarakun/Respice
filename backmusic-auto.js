// backmusic-auto: Spicetify extension that keeps your setup healthy on every Spotify launch.
//
// 1. Checks that the backmusic custom app is applied and whether a newer version exists on GitHub.
// 2. Checks every extension installed through Spicetify Marketplace: the stored record is valid,
//    the script URL is reachable, and the script is actually loaded. A reachable script that is not
//    loaded is reconnected by injecting it again.
//
// Applying backmusic updates (`spicetify apply`) is done by the PowerShell scripts in /scripts,
// because an extension running inside Spotify cannot write files or run commands.
(async function backmusicAuto() {
    const BACKMUSIC_REPO = "rolandyangg/backmusic_extension";
    const BACKMUSIC_APP_NAME = "backmusic";
    const BACKMUSIC_ROUTE = "/backmusic";
    const LAST_SEEN_SHA_KEY = "backmusic-auto:last-seen-sha";
    const MARKETPLACE_LIST_KEY = "marketplace:installed-extensions";
    const OWN_KEY_FRAGMENT = "backmusic-auto";
    const STARTUP_GRACE_MS = 15000;
    const RECHECK_INTERVAL_MS = 10 * 60 * 1000;

    const reconnectedUrls = new Set();

    while (!(window.Spicetify && Spicetify.showNotification && Spicetify.Platform && Spicetify.Menu)) {
        await sleep(300);
    }

    function sleep(ms) {
        return new Promise((resolve) => setTimeout(resolve, ms));
    }

    function notify(message, isError = false) {
        Spicetify.showNotification(message, isError);
        console.log("[backmusic-auto]", message);
    }

    // ---------- backmusic app ----------

    // Prefer Spicetify's own config; fall back to the sidebar link when the config is unavailable.
    function isBackmusicApplied() {
        const customApps = Spicetify.Config && Spicetify.Config.custom_apps;
        if (Array.isArray(customApps)) return customApps.includes(BACKMUSIC_APP_NAME);
        return Boolean(document.querySelector(`a[href="${BACKMUSIC_ROUTE}"]`));
    }

    async function waitForBackmusicApp() {
        const deadline = Date.now() + STARTUP_GRACE_MS;
        while (Date.now() < deadline) {
            if (isBackmusicApplied()) return true;
            await sleep(500);
        }
        return false;
    }

    // Returns null when GitHub cannot be reached (offline, rate limit), so other checks still run.
    async function fetchLatestBackmusicSha() {
        try {
            const response = await fetch(`https://api.github.com/repos/${BACKMUSIC_REPO}/commits/HEAD`);
            if (!response.ok) return null;
            return (await response.json()).sha;
        } catch {
            return null;
        }
    }

    // Returns a list of human-readable problems (empty when healthy).
    // An update is reported once per new GitHub commit; the PowerShell task applies it on the next start.
    async function checkBackmusic() {
        const problems = [];
        const applied = await waitForBackmusicApp();
        const latestSha = await fetchLatestBackmusicSha();
        const lastSeenSha = localStorage.getItem(LAST_SEEN_SHA_KEY);

        if (!applied) {
            problems.push("backmusic is not applied (run scripts/install.ps1 once; the task repairs it on the next start)");
        } else if (latestSha && lastSeenSha && lastSeenSha !== latestSha) {
            problems.push("backmusic has an update (the auto-update task applies it on the next Spotify start)");
        }
        if (applied && latestSha) localStorage.setItem(LAST_SEEN_SHA_KEY, latestSha);
        return problems;
    }

    // ---------- Marketplace extensions ----------

    function readJson(key) {
        try {
            return JSON.parse(localStorage.getItem(key));
        } catch {
            return null;
        }
    }

    function readInstalledExtensions() {
        const keys = readJson(MARKETPLACE_LIST_KEY);
        if (!Array.isArray(keys)) return [];
        return keys
            .filter((key) => typeof key === "string" && !key.includes(OWN_KEY_FRAGMENT))
            .map((key) => ({ key, record: readJson(key) }));
    }

    // Compares by file path only, so the same script served from another host or CDN still counts as loaded.
    function scriptPathOf(url) {
        try {
            return new URL(url, location.href).pathname.split("/").slice(-2).join("/");
        } catch {
            return url.split("?")[0];
        }
    }

    function isScriptLoaded(url) {
        const targetPath = scriptPathOf(url);
        return [...document.scripts].some((script) => script.src && scriptPathOf(script.src) === targetPath);
    }

    async function isReachable(url) {
        try {
            const response = await fetch(url, { method: "HEAD", cache: "no-store" });
            return response.ok;
        } catch {
            return false;
        }
    }

    function injectScript(url) {
        return new Promise((resolve) => {
            const script = document.createElement("script");
            script.src = url;
            script.dataset.backmusicAuto = "reconnected";
            script.onload = () => resolve(true);
            script.onerror = () => resolve(false);
            document.body.appendChild(script);
        });
    }

    // Returns { problems, reconnected, total }.
    async function checkMarketplaceExtensions() {
        const entries = readInstalledExtensions();
        const problems = [];
        const inspected = [];

        for (const { key, record } of entries) {
            const name = key.replace("marketplace:installed:", "");
            if (!record || typeof record.extensionURL !== "string") {
                problems.push(`${name}: stored record is broken (reinstall it from Marketplace)`);
                continue;
            }
            inspected.push({
                name,
                url: record.extensionURL,
                loaded: isScriptLoaded(record.extensionURL),
                reachable: await isReachable(record.extensionURL),
            });
        }

        // Reconnect only when Marketplace is proven to load extensions through script tags;
        // otherwise a reinjection could run an extension twice.
        const loadsViaScriptTags = inspected.some((item) => item.loaded);
        let reconnected = 0;

        for (const item of inspected) {
            if (item.loaded) continue;
            if (!item.reachable) {
                problems.push(`${item.name}: script URL is unreachable`);
            } else if (!loadsViaScriptTags) {
                problems.push(`${item.name}: could not confirm it is loaded (reload Spotify)`);
            } else if (reconnectedUrls.has(item.url)) {
                problems.push(`${item.name}: still not loaded after reconnect (reload Spotify)`);
            } else if (await injectScript(item.url)) {
                reconnectedUrls.add(item.url);
                reconnected += 1;
            } else {
                problems.push(`${item.name}: reconnect failed`);
            }
        }
        return { problems, reconnected, total: entries.length };
    }

    // ---------- run ----------

    async function runChecks({ silentWhenHealthy }) {
        try {
            const backmusicProblems = await checkBackmusic();
            const extensions = await checkMarketplaceExtensions();
            const problems = [...backmusicProblems, ...extensions.problems];

            if (extensions.reconnected > 0) {
                notify(`Reconnected ${extensions.reconnected} extension(s) that were not loaded.`);
            }
            if (problems.length > 0) {
                notify(`Check found ${problems.length} issue(s): ${problems.join(" / ")}`, true);
            } else if (!silentWhenHealthy) {
                notify(`All good: backmusic applied, ${extensions.total} Marketplace extension(s) loaded.`);
            }
        } catch (error) {
            console.error("[backmusic-auto]", error);
        }
    }

    new Spicetify.Menu.Item("backmusic-auto: check now", false, () => runChecks({ silentWhenHealthy: false })).register();

    await sleep(STARTUP_GRACE_MS);
    await runChecks({ silentWhenHealthy: true });
    setInterval(() => runChecks({ silentWhenHealthy: true }), RECHECK_INTERVAL_MS);
})();
