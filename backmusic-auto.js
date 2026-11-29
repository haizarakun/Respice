// backmusic-auto: Spicetify extension that watches the backmusic custom app.
// On every Spotify launch it checks that backmusic is applied and whether a newer version exists on GitHub,
// then tells you what is going on. Applying updates / repairs is done by the PowerShell scripts in /scripts
// (an extension running inside Spotify cannot write files or run `spicetify apply`).
(async function backmusicAuto() {
    const BACKMUSIC_REPO = "rolandyangg/backmusic_extension";
    const APP_ROUTE = "/backmusic";
    const STORAGE_KEY = "backmusic-auto:last-seen-sha";
    const APP_CHECK_TIMEOUT_MS = 15000;

    while (!(window.Spicetify && Spicetify.showNotification && Spicetify.Platform)) {
        await new Promise((resolve) => setTimeout(resolve, 300));
    }

    function isBackmusicApplied() {
        return Boolean(document.querySelector(`a[href="${APP_ROUTE}"]`));
    }

    async function waitForBackmusic() {
        const deadline = Date.now() + APP_CHECK_TIMEOUT_MS;
        while (Date.now() < deadline) {
            if (isBackmusicApplied()) return true;
            await new Promise((resolve) => setTimeout(resolve, 500));
        }
        return false;
    }

    async function fetchLatestSha() {
        const response = await fetch(`https://api.github.com/repos/${BACKMUSIC_REPO}/commits/HEAD`);
        if (!response.ok) throw new Error(`GitHub API returned ${response.status}`);
        return (await response.json()).sha;
    }

    async function check({ silentWhenHealthy }) {
        try {
            const applied = await waitForBackmusic();
            const latestSha = await fetchLatestSha();
            const lastSeenSha = localStorage.getItem(STORAGE_KEY);

            if (!applied) {
                Spicetify.showNotification("backmusic is not applied. Run scripts/install.ps1 (auto-repair task) to fix it.", true);
            } else if (lastSeenSha && lastSeenSha !== latestSha) {
                Spicetify.showNotification("backmusic has an update. The auto-update task applies it on the next Spotify start.");
            } else if (!silentWhenHealthy) {
                Spicetify.showNotification("backmusic is applied and up to date.");
            }
            if (applied) localStorage.setItem(STORAGE_KEY, latestSha);
        } catch (error) {
            console.error("[backmusic-auto]", error);
        }
    }

    new Spicetify.Menu.Item("backmusic-auto: check now", false, () => check({ silentWhenHealthy: false })).register();
    await check({ silentWhenHealthy: true });
})();
