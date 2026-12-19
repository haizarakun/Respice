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

    // ---------- messages (Japanese when Spotify is in Japanese, otherwise English) ----------

    const MESSAGES = {
        en: {
            menu: "backmusic-auto: Check now",
            notApplied: "backmusic is not applied (run scripts/install.ps1 once; the task repairs it on the next start)",
            hasUpdate: "backmusic has an update (applied automatically on the next Spotify start)",
            brokenRecord: (name) => `${name}: stored record is broken (reinstall it from Marketplace)`,
            unreachable: (name) => `${name}: script URL is unreachable`,
            unconfirmed: (name) => `${name}: could not confirm it is loaded (restart Spotify)`,
            stillNotLoaded: (name) => `${name}: still not loaded after reconnect (restart Spotify)`,
            reconnectFailed: (name) => `${name}: reconnect failed`,
            reconnected: (count) => `Reconnected ${count} extension(s) that were not loaded.`,
            issues: (count, list) => `Found ${count} issue(s): ${list}`,
            allGood: (count) => `All good: backmusic is applied and ${count} Marketplace extension(s) are loaded.`,
        },
        ja: {
            menu: "backmusic-auto: 今すぐチェック",
            notApplied: "backmusic が適用されていません(scripts/install.ps1 を一度実行すると、次回起動時から自動で直ります)",
            hasUpdate: "backmusic に更新があります(次回 Spotify 起動時に自動で適用されます)",
            brokenRecord: (name) => `${name}: 保存情報が壊れています(Marketplace から入れ直してください)`,
            unreachable: (name) => `${name}: スクリプトの URL に繋がりません`,
            unconfirmed: (name) => `${name}: 読み込まれているか確認できません(Spotify を再起動してください)`,
            stillNotLoaded: (name) => `${name}: 再接続しても読み込まれません(Spotify を再起動してください)`,
            reconnectFailed: (name) => `${name}: 再接続に失敗しました`,
            reconnected: (count) => `読み込まれていなかった拡張機能を ${count} 個再接続しました。`,
            issues: (count, list) => `問題が ${count} 件あります: ${list}`,
            allGood: (count) => `問題なし: backmusic は適用済み、Marketplace の拡張機能 ${count} 個も読み込まれています。`,
        },
    };

    function currentLanguage() {
        const locale = (Spicetify.Locale && Spicetify.Locale.getLocale && Spicetify.Locale.getLocale()) || navigator.language || "en";
        return locale.toLowerCase().startsWith("ja") ? "ja" : "en";
    }

    const t = MESSAGES[currentLanguage()];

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
            problems.push(t.notApplied);
        } else if (latestSha && lastSeenSha && lastSeenSha !== latestSha) {
            problems.push(t.hasUpdate);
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
                problems.push(t.brokenRecord(name));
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
                problems.push(t.unreachable(item.name));
            } else if (!loadsViaScriptTags) {
                problems.push(t.unconfirmed(item.name));
            } else if (reconnectedUrls.has(item.url)) {
                problems.push(t.stillNotLoaded(item.name));
            } else if (await injectScript(item.url)) {
                reconnectedUrls.add(item.url);
                reconnected += 1;
            } else {
                problems.push(t.reconnectFailed(item.name));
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
                notify(t.reconnected(extensions.reconnected));
            }
            if (problems.length > 0) {
                notify(t.issues(problems.length, problems.join(" / ")), true);
            } else if (!silentWhenHealthy) {
                notify(t.allGood(extensions.total));
            }
        } catch (error) {
            console.error("[backmusic-auto]", error);
        }
    }

    new Spicetify.Menu.Item(t.menu, false, () => runChecks({ silentWhenHealthy: false })).register();

    await sleep(STARTUP_GRACE_MS);
    await runChecks({ silentWhenHealthy: true });
    setInterval(() => runChecks({ silentWhenHealthy: true }), RECHECK_INTERVAL_MS);
})();
