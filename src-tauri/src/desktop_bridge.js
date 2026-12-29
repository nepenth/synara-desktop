(() => {
  if (window.top !== window) return;
  const protocol = window.location?.protocol ?? "";
  const hostname = window.location?.hostname ?? "";
  const isAppOrigin =
    protocol === "tauri:" ||
    hostname === "tauri.localhost" ||
    hostname === "localhost" ||
    hostname === "127.0.0.1";
  if (!isAppOrigin) return;

  const invoke = (command, args) => {
    if (typeof window.__TAURI_INTERNALS__?.invoke !== "function") {
      throw new Error("Tauri IPC bridge is unavailable");
    }
    return window.__TAURI_INTERNALS__.invoke(command, args ?? {});
  };

  window.__SYNARA_DESKTOP__ = {
    platform: "tauri",
    supportsTray: true,
    supportsGlobalShortcuts: true,
    supportsIntegrationStatus: true,
    supportsTrayState: true,
    supportsUpdater: false,
    supportsMediaPermissions: true,
    supportsSecureSecretStore: false,
    supportsSpellcheck: true,
    desktopEnvironment: "unknown",
    sessionType: "unknown",
    // "floating" | "tiling"; the shell overrides it at startup (F1).
    windowEnvironment: "floating",
    routes: Object.freeze({
      later: "/inbox/later/",
      notifications: "/inbox/notifications/",
      settings: "/settings/",
    }),
    invoke,
  };
})();
