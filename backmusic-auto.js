// backmusic-auto: Spicetify extension that keeps your setup healthy on every Spotify launch.
//
// 1. Checks that the backmusic custom app is applied and whether a newer version exists on GitHub.
// 2. Checks every extension installed through Spicetify Marketplace: the stored record is valid,
//    the script URL is reachable, and the script is actually loaded. A reachable script that is not
//    loaded is reconnected by injecting it again.
// 3. On a Japanese Spotify, translates the English UI text of other extensions and custom apps.
//
// Applying updates and repairs (`spicetify apply`) is done by backmusic-auto.ps1,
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
            notApplied: "backmusic is not applied (run backmusic-auto.ps1 once; it repairs itself after that)",
            hasUpdate: "backmusic has an update (applied automatically on the next Spotify start)",
            brokenRecord: (name) => `${name}: stored record is broken (reinstall it from Marketplace)`,
            unreachable: (name) => `${name}: script URL is unreachable`,
            unconfirmed: (name) => `${name}: could not confirm it is loaded (restart Spotify)`,
            stillNotLoaded: (name) => `${name}: still not loaded after reconnect (restart Spotify)`,
            reconnectFailed: (name) => `${name}: reconnect failed`,
            reconnected: (count) => `Reconnected ${count} extension(s) that were not loaded.`,
            issues: (count, list) => `Found ${count} issue(s): ${list}`,
            allGood: (count) => `All good: backmusic is applied and ${count} Marketplace extension(s) are loaded.`,
            reapplied: "Spotify had been reset to normal, so Spicetify was re-applied automatically.",
            restored: (names) => `Restored your previous extensions: ${names}`,
            installed: (names) => `Installed / updated: ${names}`,
        },
        ja: {
            menu: "backmusic-auto: 今すぐチェック",
            notApplied: "backmusic が適用されていません(backmusic-auto.ps1 を一度実行すると、以後は自動で直ります)",
            hasUpdate: "backmusic に更新があります(次回 Spotify 起動時に自動で適用されます)",
            brokenRecord: (name) => `${name}: 保存情報が壊れています(Marketplace から入れ直してください)`,
            unreachable: (name) => `${name}: スクリプトの URL に繋がりません`,
            unconfirmed: (name) => `${name}: 読み込まれているか確認できません(Spotify を再起動してください)`,
            stillNotLoaded: (name) => `${name}: 再接続しても読み込まれません(Spotify を再起動してください)`,
            reconnectFailed: (name) => `${name}: 再接続に失敗しました`,
            reconnected: (count) => `読み込まれていなかった拡張機能を ${count} 個再接続しました。`,
            issues: (count, list) => `問題が ${count} 件あります: ${list}`,
            allGood: (count) => `問題なし: backmusic は適用済み、Marketplace の拡張機能 ${count} 個も読み込まれています。`,
            reapplied: "Spotify が通常版に戻っていたので、自動で Spicetify を当て直しました。",
            restored: (names) => `過去の拡張機能を適用しました: ${names}`,
            installed: (names) => `導入・更新しました: ${names}`,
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

    // ---------- translation of other extensions / custom apps (Japanese Spotify only) ----------
    //
    // Replaces English UI text added by extensions and custom apps with Japanese.
    // Only whole strings that exactly match the table are replaced, and song, artist, album and
    // lyrics areas are never touched, so titles such as a song called "Settings" stay as they are.
    // Your own entries go in translations.json next to backmusic-auto.ps1 (they override these).

    const USER_TRANSLATIONS = /*USER_TRANSLATIONS*/{};

    const BUILTIN_TRANSLATIONS = {
        "Settings": "設定", "Options": "オプション", "Preferences": "環境設定", "General": "一般",
        "Save": "保存", "Cancel": "キャンセル", "Close": "閉じる", "Apply": "適用", "Reset": "リセット",
        "Reset to default": "初期設定に戻す", "Restore defaults": "初期設定に戻す", "Default": "デフォルト",
        "Enable": "有効にする", "Disable": "無効にする", "Enabled": "有効", "Disabled": "無効",
        "On": "オン", "Off": "オフ", "Yes": "はい", "No": "いいえ", "OK": "OK", "Done": "完了",
        "Add": "追加", "Remove": "削除", "Delete": "削除", "Edit": "編集", "Rename": "名前を変更",
        "Copy": "コピー", "Paste": "貼り付け", "Import": "インポート", "Export": "エクスポート",
        "Search": "検索", "Search...": "検索…", "Filter": "フィルター", "Sort": "並べ替え", "Sort by": "並べ替え",
        "Refresh": "更新", "Reload": "再読み込み", "Update": "アップデート", "Updates": "アップデート",
        "Update available": "アップデートがあります", "Install": "インストール", "Uninstall": "アンインストール",
        "Installed": "インストール済み", "Download": "ダウンロード", "Loading...": "読み込み中…", "Loading": "読み込み中",
        "Back": "戻る", "Next": "次へ", "Previous": "前へ", "More": "もっと見る", "Show more": "もっと見る",
        "Show less": "表示を減らす", "Details": "詳細", "About": "概要", "Help": "ヘルプ", "Info": "情報",
        "Theme": "テーマ", "Themes": "テーマ", "Extensions": "拡張機能", "Apps": "アプリ", "Snippets": "スニペット",
        "Color scheme": "カラースキーム", "Appearance": "外観", "Language": "言語", "Advanced": "詳細設定",
        "Error": "エラー", "Warning": "警告", "Success": "成功", "Failed": "失敗しました",
        "Something went wrong": "問題が発生しました", "No results": "結果がありません", "No results found": "結果が見つかりません",
        "Are you sure?": "よろしいですか?", "Confirm": "確認", "Continue": "続行", "Submit": "送信",
        "Name": "名前", "Description": "説明", "Version": "バージョン", "Author": "作者", "Size": "サイズ",
        "Date": "日付", "Duration": "再生時間", "Title": "タイトル", "Type": "種類", "Status": "状態",
        "Volume": "音量", "Speed": "速度", "Lyrics": "歌詞", "Queue": "再生キュー", "Shuffle": "シャッフル",
        "Repeat": "リピート", "Play": "再生", "Pause": "一時停止", "Skip": "スキップ", "Playlist": "プレイリスト",
        "Playlists": "プレイリスト", "Liked Songs": "お気に入りの曲", "Statistics": "統計", "Stats": "統計",
        "Top Tracks": "トップトラック", "Top Artists": "トップアーティスト", "Top Genres": "トップジャンル",
        "Recently Played": "最近再生した曲", "Last 4 Weeks": "過去4週間", "Last 6 Months": "過去6か月", "All Time": "全期間",
        "Full Screen": "全画面", "Fullscreen": "全画面", "Exit fullscreen": "全画面を終了",
        "Keyboard shortcuts": "キーボードショートカット", "Changelog": "更新履歴", "Report a bug": "不具合を報告",
    };

    const SKIP_AREAS = [
        '[data-testid="tracklist-row"]', '[role="row"]', '[data-testid="now-playing-widget"]',
        ".main-nowPlayingBar-container", ".main-entityHeader-container", '[data-testid="entityTitle"]',
        '[data-encore-id="card"]', ".lyrics-lyrics-container", "input", "textarea", "[contenteditable]",
    ].join(", ");

    const TRANSLATED_ATTRIBUTES = ["placeholder", "title", "aria-label"];

    function buildTranslationTable() {
        const table = new Map();
        for (const [english, japanese] of Object.entries({ ...BUILTIN_TRANSLATIONS, ...USER_TRANSLATIONS })) {
            if (typeof japanese === "string" && japanese) table.set(english.trim().toLowerCase(), japanese);
        }
        return table;
    }

    function startTranslating() {
        const table = buildTranslationTable();

        function translate(text) {
            if (!text) return null;
            const trimmed = text.trim();
            if (!trimmed || !/[A-Za-z]/.test(trimmed)) return null;
            const japanese = table.get(trimmed.toLowerCase());
            return japanese ? text.replace(trimmed, japanese) : null;
        }

        function isSkipped(element) {
            return !element || Boolean(element.closest(SKIP_AREAS));
        }

        function translateTree(root) {
            if (root.nodeType === Node.TEXT_NODE) {
                if (isSkipped(root.parentElement)) return;
                const result = translate(root.nodeValue);
                if (result) root.nodeValue = result;
                return;
            }
            if (root.nodeType !== Node.ELEMENT_NODE || isSkipped(root)) return;

            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
            for (let node = walker.nextNode(); node; node = walker.nextNode()) {
                if (isSkipped(node.parentElement)) continue;
                const result = translate(node.nodeValue);
                if (result) node.nodeValue = result;
            }
            for (const element of [root, ...root.querySelectorAll("[placeholder], [title], [aria-label]")]) {
                if (isSkipped(element)) continue;
                for (const name of TRANSLATED_ATTRIBUTES) {
                    const result = translate(element.getAttribute(name));
                    if (result) element.setAttribute(name, result);
                }
            }
        }

        // Batch DOM changes and translate once per frame
        let pending = new Set();
        let scheduled = false;
        const observer = new MutationObserver((mutations) => {
            for (const mutation of mutations) {
                if (mutation.type === "characterData") pending.add(mutation.target);
                else mutation.addedNodes.forEach((node) => pending.add(node));
            }
            if (scheduled) return;
            scheduled = true;
            requestAnimationFrame(() => {
                const nodes = pending;
                pending = new Set();
                scheduled = false;
                nodes.forEach((node) => node.isConnected && translateTree(node));
            });
        });

        translateTree(document.body);
        observer.observe(document.body, { childList: true, subtree: true, characterData: true });

        // Notifications from other extensions are not in the page tree until shown; translate the text itself
        const showNotification = Spicetify.showNotification.bind(Spicetify);
        Spicetify.showNotification = (message, ...rest) =>
            showNotification(typeof message === "string" ? translate(message) || message : message, ...rest);
    }

    if (currentLanguage() === "ja") startTranslating();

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

    // ---------- notice from backmusic-auto.ps1 ----------
    //
    // After an automatic repair, backmusic-auto.ps1 leaves its results in backmusic-auto-notice.js.
    // Show them once (the id prevents showing the same notice again on the next launch).

    const LAST_NOTICE_KEY = "backmusic-auto:last-notice";

    async function showRepairNotice() {
        for (let tries = 0; tries < 20 && !window.__backmusicAutoNotice; tries++) await sleep(500);
        const notice = window.__backmusicAutoNotice;
        if (!notice || localStorage.getItem(LAST_NOTICE_KEY) === notice.id) return;
        localStorage.setItem(LAST_NOTICE_KEY, notice.id);

        const lines = [];
        if (notice.reapplied) lines.push(t.reapplied);
        if (notice.restored && notice.restored.length) lines.push(t.restored(notice.restored.join(", ")));
        if (notice.installed && notice.installed.length) lines.push(t.installed(notice.installed.join(", ")));
        if (lines.length) notify(lines.join(" "));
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

    showRepairNotice();
    await sleep(STARTUP_GRACE_MS);
    await runChecks({ silentWhenHealthy: true });
    setInterval(() => runChecks({ silentWhenHealthy: true }), RECHECK_INTERVAL_MS);
})();
