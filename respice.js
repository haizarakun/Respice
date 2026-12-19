// Respice: Spicetify extension that keeps your setup healthy on every Spotify launch.
//
// 1. Checks every extension installed through Spicetify Marketplace: the stored record is valid,
//    the script URL is reachable, and the script is actually loaded. A reachable script that is not
//    loaded is reconnected by injecting it again.
// 2. Keeps Marketplace extensions up to date: checks their GitHub branch and switches to the newest commit.
// 3. On a Japanese Spotify, translates the English UI text of other extensions and custom apps.
//
// Applying updates and repairs (`spicetify apply`) is done by respice.ps1,
// because an extension running inside Spotify cannot write files or run commands.
(async function respice() {
    const MARKETPLACE_LIST_KEY = "marketplace:installed-extensions";
    const OWN_KEY_FRAGMENTS = ["respice", "backmusic-auto"];
    const STARTUP_GRACE_MS = 15000;
    const RECHECK_INTERVAL_MS = 10 * 60 * 1000;

    const reconnectedUrls = new Set();

    while (!(window.Spicetify && Spicetify.showNotification && Spicetify.Platform && Spicetify.Menu)) {
        await sleep(300);
    }

    // ---------- messages (Japanese when Spotify is in Japanese, otherwise English) ----------

    const MESSAGES = {
        en: {
            menu: "Respice: Check now",
            brokenRecord: (name) => `${name}: stored record is broken (reinstall it from Marketplace)`,
            unreachable: (name) => `${name}: script URL is unreachable`,
            unconfirmed: (name) => `${name}: could not confirm it is loaded (restart Spotify)`,
            stillNotLoaded: (name) => `${name}: still not loaded after reconnect (restart Spotify)`,
            reconnectFailed: (name) => `${name}: reconnect failed`,
            reconnected: (count) => `Reconnected ${count} extension(s) that were not loaded.`,
            extensionsUpdated: (names) => `Updated: ${names}. Restart Spotify to use the new version.`,
            updatesAvailable: (names) => `Updates available: ${names}. Use "Respice: Update extensions now" in the profile menu.`,
            noUpdates: "All extensions are up to date.",
            updateNowMenu: "Respice: Update extensions now",
            autoUpdateMenu: "Respice: Update extensions automatically",
            autoUpdateOn: "Extensions will be updated automatically.",
            autoUpdateOff: "Extensions will only be checked; you choose when to update.",
            found: (names) => `Found extensions that are not enabled: ${names} (enable them yourself, or set "manualExtensions" to "auto" in settings.json)`,
            issues: (count, list) => `Found ${count} issue(s): ${list}`,
            allGood: (count) => `All good: ${count} Marketplace extension(s) are loaded.`,
            reapplied: "Spotify had been reset to normal, so Spicetify was re-applied automatically.",
            restored: (names) => `Restored your previous extensions: ${names}`,
            installed: (names) => `Installed / updated: ${names}`,
        },
        ja: {
            menu: "Respice: 今すぐチェック",
            brokenRecord: (name) => `${name}: 保存情報が壊れています(Marketplace から入れ直してください)`,
            unreachable: (name) => `${name}: スクリプトの URL に繋がりません`,
            unconfirmed: (name) => `${name}: 読み込まれているか確認できません(Spotify を再起動してください)`,
            stillNotLoaded: (name) => `${name}: 再接続しても読み込まれません(Spotify を再起動してください)`,
            reconnectFailed: (name) => `${name}: 再接続に失敗しました`,
            reconnected: (count) => `読み込まれていなかった拡張機能を ${count} 個再接続しました。`,
            extensionsUpdated: (names) => `拡張機能を更新しました: ${names}(Spotify を再起動すると新しい版になります)`,
            updatesAvailable: (names) => `拡張機能の更新があります: ${names}(プロフィールメニューの「Respice: 拡張機能を今すぐ更新」で更新できます)`,
            noUpdates: "拡張機能はすべて最新です。",
            updateNowMenu: "Respice: 拡張機能を今すぐ更新",
            autoUpdateMenu: "Respice: 拡張機能を自動で更新",
            autoUpdateOn: "拡張機能を自動で更新します。",
            autoUpdateOff: "拡張機能は確認だけ行い、更新は自分で選びます。",
            found: (names) => `有効になっていない拡張機能があります: ${names}(自分で有効にするか、settings.json の "manualExtensions" を "auto" にすると自動で入ります)`,
            issues: (count, list) => `問題が ${count} 件あります: ${list}`,
            allGood: (count) => `問題なし: Marketplace の拡張機能 ${count} 個はすべて読み込まれています。`,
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
        console.log("[respice]", message);
    }

    // ---------- translation of other extensions / custom apps (Japanese Spotify only) ----------
    //
    // Replaces English UI text added by extensions and custom apps with Japanese.
    // Only whole strings that exactly match the table are replaced, and song, artist, album and
    // lyrics areas are never touched, so titles such as a song called "Settings" stay as they are.
    // Your own entries go in translations.json next to respice.ps1 (they override these).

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
            .filter((key) => typeof key === "string" && !OWN_KEY_FRAGMENTS.some((fragment) => key.includes(fragment)))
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
            script.dataset.respice = "reconnected";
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

    // ---------- automatic updates for Marketplace extensions ----------
    //
    // Marketplace remembers which GitHub repository and branch each extension came from.
    // Respice asks GitHub for the newest commit of that branch, and when it changed, points the
    // stored script URL at that exact commit, so the next Spotify start loads the new version
    // (CDNs such as jsDelivr otherwise keep serving an old copy of a branch for hours or days).

    const UPDATE_INTERVAL_MS = 6 * 60 * 60 * 1000;

    // "auto" or "manual". Comes from settings.json (built in by respice.ps1); the profile menu toggle overrides it.
    const SETTINGS = /*SETTINGS*/{};
    const AUTO_UPDATE_KEY = "respice:auto-update";

    function isAutoUpdate() {
        const choice = localStorage.getItem(AUTO_UPDATE_KEY);
        if (choice === "auto" || choice === "manual") return choice === "auto";
        return SETTINGS.extensionUpdates !== "manual";
    }

    let pendingUpdates = [];
    const SHA_KEY_PREFIX = "respice:ext-sha:";

    async function fetchBranchSha(user, repo, branch) {
        try {
            const response = await fetch(`https://api.github.com/repos/${user}/${repo}/commits/${encodeURIComponent(branch)}`);
            if (!response.ok) return null;
            return (await response.json()).sha;
        } catch {
            return null;
        }
    }

    // Rewrites a jsDelivr or raw.githubusercontent URL so it points at one commit. Returns null for other hosts.
    function pinUrlToCommit(url, user, repo, sha) {
        const jsdelivr = new RegExp(`(cdn\\.jsdelivr\\.net/gh/${user}/${repo})@[^/]+/`, "i");
        if (jsdelivr.test(url)) return url.replace(jsdelivr, `$1@${sha}/`);
        const raw = new RegExp(`(raw\\.githubusercontent\\.com/${user}/${repo})/[^/]+/`, "i");
        if (raw.test(url)) return url.replace(raw, `$1/${sha}/`);
        return null;
    }

    // Finds extensions whose GitHub branch has a newer commit than the version in use.
    async function findMarketplaceUpdates() {
        const updates = [];
        for (const { key, record } of readInstalledExtensions()) {
            if (!record || !record.user || !record.repo || typeof record.extensionURL !== "string") continue;
            const sha = await fetchBranchSha(record.user, record.repo, record.branch || "HEAD");
            if (!sha) continue;

            const shaKey = SHA_KEY_PREFIX + key;
            const knownSha = localStorage.getItem(shaKey);
            if (!knownSha) localStorage.setItem(shaKey, sha);   // first sight only records the version
            if (!knownSha || knownSha === sha) continue;

            const pinnedUrl = pinUrlToCommit(record.extensionURL, record.user, record.repo, sha);
            if (!pinnedUrl || pinnedUrl === record.extensionURL) continue;
            updates.push({ key, record, sha, pinnedUrl, name: record.title || key.replace("marketplace:installed:", "") });
        }
        return updates;
    }

    function applyUpdates(updates) {
        for (const update of updates) {
            localStorage.setItem(update.key, JSON.stringify({ ...update.record, extensionURL: update.pinnedUrl }));
            localStorage.setItem(SHA_KEY_PREFIX + update.key, update.sha);
        }
        if (updates.length > 0) notify(t.extensionsUpdated(updates.map((update) => update.name).join(", ")));
    }

    async function checkMarketplaceUpdates() {
        pendingUpdates = await findMarketplaceUpdates();
        if (pendingUpdates.length === 0) return;
        if (isAutoUpdate()) {
            applyUpdates(pendingUpdates);
            pendingUpdates = [];
        } else {
            notify(t.updatesAvailable(pendingUpdates.map((update) => update.name).join(", ")));
        }
    }

    async function updateNow() {
        if (pendingUpdates.length === 0) pendingUpdates = await findMarketplaceUpdates();
        if (pendingUpdates.length === 0) notify(t.noUpdates);
        applyUpdates(pendingUpdates);
        pendingUpdates = [];
    }

    // ---------- notice from respice.ps1 ----------
    //
    // After an automatic repair, respice.ps1 leaves its results in respice-notice.js.
    // Show them once (the id prevents showing the same notice again on the next launch).

    const LAST_NOTICE_KEY = "respice:last-notice";

    async function showRepairNotice() {
        for (let tries = 0; tries < 20 && !window.__respiceNotice; tries++) await sleep(500);
        const notice = window.__respiceNotice;
        if (!notice || localStorage.getItem(LAST_NOTICE_KEY) === notice.id) return;
        localStorage.setItem(LAST_NOTICE_KEY, notice.id);

        const lines = [];
        if (notice.reapplied) lines.push(t.reapplied);
        if (notice.restored && notice.restored.length) lines.push(t.restored(notice.restored.join(", ")));
        if (notice.installed && notice.installed.length) lines.push(t.installed(notice.installed.join(", ")));
        if (notice.found && notice.found.length) lines.push(t.found(notice.found.join(", ")));
        if (lines.length) notify(lines.join(" "));
    }

    // ---------- run ----------

    async function runChecks({ silentWhenHealthy }) {
        try {
            const extensions = await checkMarketplaceExtensions();
            const problems = extensions.problems;

            if (extensions.reconnected > 0) {
                notify(t.reconnected(extensions.reconnected));
            }
            if (problems.length > 0) {
                notify(t.issues(problems.length, problems.join(" / ")), true);
            } else if (!silentWhenHealthy) {
                notify(t.allGood(extensions.total));
            }
        } catch (error) {
            console.error("[respice]", error);
        }
    }

    new Spicetify.Menu.Item(t.menu, false, () => runChecks({ silentWhenHealthy: false })).register();
    new Spicetify.Menu.Item(t.updateNowMenu, false, updateNow).register();
    const autoUpdateItem = new Spicetify.Menu.Item(t.autoUpdateMenu, isAutoUpdate(), () => {
        const turnOn = !isAutoUpdate();
        localStorage.setItem(AUTO_UPDATE_KEY, turnOn ? "auto" : "manual");
        autoUpdateItem.setState(turnOn);
        notify(turnOn ? t.autoUpdateOn : t.autoUpdateOff);
    });
    autoUpdateItem.register();

    showRepairNotice();
    await sleep(STARTUP_GRACE_MS);
    await runChecks({ silentWhenHealthy: true });
    setInterval(() => runChecks({ silentWhenHealthy: true }), RECHECK_INTERVAL_MS);
    await checkMarketplaceUpdates();
    setInterval(checkMarketplaceUpdates, UPDATE_INTERVAL_MS);
})();
