import assert from 'node:assert/strict';
import test from 'node:test';
import {
  createLocalStorageSettingsStore,
  defaultDesktopPlatformSettings,
  defaultSettings,
  defaultSharedSettings,
  mergeSettingsSnapshot,
  splitSettings,
  type SettingsStorage,
} from '../settings';

type MemoryStorage = SettingsStorage & {
  getObject: (key: string) => Record<string, unknown> | undefined;
};

const createMemoryStorage = (initialValues: Record<string, string> = {}): MemoryStorage => {
  const values = new Map(Object.entries(initialValues));

  return {
    getItem: (key) => values.get(key) ?? null,
    setItem: (key, value) => {
      values.set(key, value);
    },
    getObject: (key) => {
      const value = values.get(key);
      if (!value) return undefined;
      return JSON.parse(value) as Record<string, unknown>;
    },
  };
};

test('encrypted state events setting defaults on and is shared', () => {
  const store = createLocalStorageSettingsStore(createMemoryStorage());
  assert.equal(defaultSharedSettings.encryptedStateEvents, true);
  assert.equal(defaultSettings.encryptedStateEvents, true);
  assert.equal(store.getSharedSettings().encryptedStateEvents, true);
  store.setSettings({ ...defaultSettings, encryptedStateEvents: false });
  assert.equal(store.getSharedSettings().encryptedStateEvents, false);
});

test('exclude unverified devices setting defaults off and is shared', () => {
  const store = createLocalStorageSettingsStore(createMemoryStorage());
  assert.equal(defaultSharedSettings.excludeUnverifiedDevices, false);
  assert.equal(defaultSettings.excludeUnverifiedDevices, false);
  assert.equal(store.getSharedSettings().excludeUnverifiedDevices, false);
  store.setSettings({ ...defaultSettings, excludeUnverifiedDevices: true });
  assert.equal(store.getSharedSettings().excludeUnverifiedDevices, true);
});

test('the room list collapse is a per-device platform setting, shown by default', () => {
  const storage = createMemoryStorage();
  const store = createLocalStorageSettingsStore(storage);
  assert.equal(defaultSettings.roomListCollapsed, false);
  assert.equal('roomListCollapsed' in store.getSharedSettings(), false);
  store.setSettings({ ...defaultSettings, roomListCollapsed: true });
  assert.equal(storage.getObject('platformSettings')?.roomListCollapsed, true);
  assert.equal(createLocalStorageSettingsStore(storage).getSettings().roomListCollapsed, true);
  // Anything but `true` reads as shown.
  const odd = createMemoryStorage({ platformSettings: '{"roomListCollapsed":"yes"}' });
  assert.equal(createLocalStorageSettingsStore(odd).getSettings().roomListCollapsed, false);
});

test('tiling mode is a per-device platform setting on Auto, and odd values read as Auto', () => {
  const storage = createMemoryStorage();
  const store = createLocalStorageSettingsStore(storage);
  assert.equal(defaultDesktopPlatformSettings.tilingMode, 'auto');
  assert.equal('tilingMode' in store.getSharedSettings(), false);
  store.setSettings({ ...defaultSettings, tilingMode: 'off' });
  assert.equal(storage.getObject('platformSettings')?.tilingMode, 'off');
  assert.equal(createLocalStorageSettingsStore(storage).getSettings().tilingMode, 'off');
  for (const stored of ['"yes"', 'true', '1', 'null']) {
    const odd = createMemoryStorage({ platformSettings: `{"tilingMode":${stored}}` });
    assert.equal(createLocalStorageSettingsStore(odd).getSettings().tilingMode, 'auto', stored);
  }
});

test("the What's new record is a per-device setting that keeps only a version", () => {
  const storage = createMemoryStorage();
  const store = createLocalStorageSettingsStore(storage);
  assert.equal(defaultDesktopPlatformSettings.whatsNewSeenVersion, '');
  assert.equal('whatsNewSeenVersion' in store.getSharedSettings(), false);
  store.setSettings({ ...defaultSettings, whatsNewSeenVersion: '3.2.0' });
  assert.equal(storage.getObject('platformSettings')?.whatsNewSeenVersion, '3.2.0');
  assert.equal(storage.getObject('settings')?.whatsNewSeenVersion, undefined);
  assert.equal(createLocalStorageSettingsStore(storage).getSettings().whatsNewSeenVersion, '3.2.0');
  for (const stored of ['"yes"', 'true', '3', 'null', '"3.2"', '"<b>3.2.0</b>"']) {
    const odd = createMemoryStorage({ platformSettings: `{"whatsNewSeenVersion":${stored}}` });
    assert.equal(
      createLocalStorageSettingsStore(odd).getSettings().whatsNewSeenVersion,
      '',
      stored
    );
  }
});

test('vim-style list keys are a per-device setting on Auto until chosen', () => {
  const storage = createMemoryStorage();
  const store = createLocalStorageSettingsStore(storage);
  assert.equal(defaultDesktopPlatformSettings.vimListKeys, 'auto');
  assert.equal('vimListKeys' in store.getSharedSettings(), false);
  store.setSettings({ ...defaultSettings, vimListKeys: 'off' });
  assert.equal(storage.getObject('platformSettings')?.vimListKeys, 'off');
  assert.equal(createLocalStorageSettingsStore(storage).getSettings().vimListKeys, 'off');
  for (const stored of ['"yes"', 'true', '1', 'null']) {
    const odd = createMemoryStorage({ platformSettings: `{"vimListKeys":${stored}}` });
    assert.equal(createLocalStorageSettingsStore(odd).getSettings().vimListKeys, 'auto', stored);
  }
});

test('font settings default to the platform fonts and store only sanitized families', () => {
  assert.equal(defaultSharedSettings.interfaceFont, 'default');
  assert.equal(defaultSharedSettings.monospaceFont, 'default');
  assert.equal(defaultSharedSettings.followSystemPalette, false);
  const storage = createMemoryStorage({
    settings: JSON.stringify({
      interfaceFont: 'comic',
      interfaceFontFamily: 'Inter"; } body { display: none } /*',
      monospaceFont: 'custom',
      monospaceFontFamily: 'JetBrains Mono, url(x)',
      followSystemPalette: 'yes',
    }),
  });
  const shared = createLocalStorageSettingsStore(storage).getSharedSettings();
  assert.equal(shared.interfaceFont, 'default');
  assert.equal(shared.interfaceFontFamily, 'Inter body display none');
  assert.equal(shared.monospaceFont, 'custom');
  assert.equal(shared.monospaceFontFamily, 'JetBrains Mono, urlx');
  assert.equal(shared.followSystemPalette, false);
});

test('modernization opt-in settings default off', () => {
  const store = createLocalStorageSettingsStore(createMemoryStorage());

  assert.equal(defaultSettings.experimentalWidgetsEnabled, false);
  assert.deepEqual(defaultSettings.agentWidgetEntries, []);
  assert.equal(store.getSettings().experimentalWidgetsEnabled, false);
  assert.deepEqual(store.getSettings().agentWidgetEntries, []);
  assert.equal(defaultSettings.indexedMessageSearch, true);
  assert.equal(defaultSettings.gifOnboardingDismissed, false);
  assert.equal(store.getSettings().indexedMessageSearch, true);
  assert.equal('timelineVirtualizationEnabled' in store.getSettings(), false);
  assert.equal(defaultSettings.desktopDiagnosticsEnabled, false);
  assert.equal(defaultSettings.desktopDiagnosticsPerformance, false);
  assert.equal(defaultSettings.desktopDiagnosticsSession, false);
  assert.equal(defaultSettings.desktopDiagnosticsRoomState, false);
  assert.equal(defaultSettings.desktopDiagnosticsOverlay, false);
});

test('GIF search, inline GIF links and X posts default on; link previews default to trusted rooms', () => {
  const store = createLocalStorageSettingsStore(createMemoryStorage());

  assert.equal(defaultSettings.gifSearchEnabled, true);
  assert.equal(defaultSettings.inlineGifLinks, true);
  assert.equal(defaultSettings.xEmbeds, true);
  assert.equal(defaultSettings.linkPreviews, 'trusted');
  assert.equal(store.getSettings().linkPreviews, 'trusted');
  assert.equal(store.getSettings().gifSearchEnabled, true);
  assert.equal(store.getSettings().xEmbeds, true);
});

test('settings saved before 2.5 turn GIFs and X posts on once; later choices stay', () => {
  const storage = createMemoryStorage({
    settings: JSON.stringify({ gifSearchEnabled: false, inlineGifLinks: false, xEmbeds: false }),
  });
  const store = createLocalStorageSettingsStore(storage);
  const migrated = store.getSharedSettings();
  assert.equal(migrated.gifSearchEnabled, true);
  assert.equal(migrated.inlineGifLinks, true);
  assert.equal(migrated.xEmbeds, true);
  assert.equal(migrated.linkPreviews, 'trusted');

  // Turning one off afterwards is a choice and survives the next read.
  store.setSharedSettings({ ...migrated, xEmbeds: false });
  assert.equal(storage.getObject('settings')?.previewDefaultsVersion, 4);
  assert.equal(store.getSharedSettings().xEmbeds, false);
  assert.equal(store.getSharedSettings().gifSearchEnabled, true);
});

test('settings saved by 2.5 to 2.7 enable trusted-room link previews once and keep GIF and X choices', () => {
  const storage = createMemoryStorage({
    settings: JSON.stringify({
      gifSearchEnabled: false,
      inlineGifLinks: false,
      xEmbeds: false,
      linkPreviews: false,
      previewDefaultsVersion: 2,
    }),
  });
  const store = createLocalStorageSettingsStore(storage);
  const migrated = store.getSharedSettings();
  assert.equal(migrated.linkPreviews, 'trusted');
  assert.equal(migrated.gifSearchEnabled, false);
  assert.equal(migrated.inlineGifLinks, false);
  assert.equal(migrated.xEmbeds, false);

  store.setSharedSettings({ ...migrated, linkPreviews: 'never' });
  assert.equal(storage.getObject('settings')?.previewDefaultsVersion, 4);
  assert.equal(store.getSharedSettings().linkPreviews, 'never');
});

test('v3 boolean linkPreviews migrates true to trusted and preserves false as never', () => {
  const optedOut = createLocalStorageSettingsStore(
    createMemoryStorage({
      settings: JSON.stringify({
        linkPreviews: false,
        previewDefaultsVersion: 3,
      }),
    })
  ).getSharedSettings();
  assert.equal(optedOut.linkPreviews, 'never');

  const defaultOn = createLocalStorageSettingsStore(
    createMemoryStorage({
      settings: JSON.stringify({
        linkPreviews: true,
        previewDefaultsVersion: 3,
      }),
    })
  ).getSharedSettings();
  assert.equal(defaultOn.linkPreviews, 'trusted');
});

test('settings written by a newer version are left alone after a downgrade', () => {
  const storage = createMemoryStorage({
    settings: JSON.stringify({
      gifSearchEnabled: false,
      inlineGifLinks: false,
      xEmbeds: false,
      linkPreviews: 'never',
      previewDefaultsVersion: 5,
    }),
  });
  const settings = createLocalStorageSettingsStore(storage).getSharedSettings();
  assert.equal(settings.linkPreviews, 'never');
  assert.equal(settings.gifSearchEnabled, false);
  assert.equal(settings.xEmbeds, false);
  assert.equal(settings.previewDefaultsVersion, 5);
});

test('shared settings defaults exclude desktop shortcut settings', () => {
  assert.equal('desktopShortcutShow' in defaultSharedSettings, false);
  assert.equal(
    defaultDesktopPlatformSettings.desktopShortcutShow,
    defaultSettings.desktopShortcutShow
  );
});

test('desktop shortcut defaults use three modifiers and stay on', () => {
  assert.deepEqual(
    [
      defaultSettings.desktopShortcutShow,
      defaultSettings.desktopShortcutLater,
      defaultSettings.desktopShortcutNotifications,
    ],
    ['CmdOrCtrl+Alt+Shift+M', 'CmdOrCtrl+Alt+Shift+L', 'CmdOrCtrl+Alt+Shift+N']
  );
});

test('stored pre-2.3 shortcut defaults move to the new defaults; custom and cleared ones stay', () => {
  const retired = createLocalStorageSettingsStore(
    createMemoryStorage({
      platformSettings: JSON.stringify({
        desktopShortcutShow: 'CmdOrCtrl+Shift+C',
        desktopShortcutLater: 'CmdOrCtrl+Shift+L',
        desktopShortcutNotifications: 'CmdOrCtrl+Shift+N',
      }),
    })
  );
  assert.equal(retired.getPlatformSettings().desktopShortcutShow, 'CmdOrCtrl+Alt+Shift+M');
  assert.equal(retired.getPlatformSettings().desktopShortcutNotifications, 'CmdOrCtrl+Alt+Shift+N');

  const customised = createLocalStorageSettingsStore(
    createMemoryStorage({
      platformSettings: JSON.stringify({
        desktopShortcutShow: 'CmdOrCtrl+Shift+C',
        desktopShortcutLater: '',
        desktopShortcutNotifications: 'CmdOrCtrl+Shift+N',
      }),
    })
  );
  assert.equal(customised.getPlatformSettings().desktopShortcutShow, 'CmdOrCtrl+Shift+C');
  // An empty value is a turned-off shortcut, not a missing one.
  assert.equal(customised.getPlatformSettings().desktopShortcutLater, '');
});

test('settings store reads legacy desktop shortcuts from the shared settings blob', () => {
  const store = createLocalStorageSettingsStore(
    createMemoryStorage({
      settings: JSON.stringify({
        themeId: 'aurora',
        timelineVirtualizationEnabled: false,
        desktopShortcutShow: 'CmdOrCtrl+1',
        desktopShortcutLater: 'CmdOrCtrl+2',
        desktopShortcutNotifications: 'CmdOrCtrl+3',
      }),
    })
  );

  assert.equal(store.getSharedSettings().themeId, 'aurora');
  // A retired key in the stored blob is ignored, not carried forward.
  assert.equal('timelineVirtualizationEnabled' in store.getSharedSettings(), false);
  assert.equal('desktopShortcutShow' in store.getSharedSettings(), false);
  assert.deepEqual(store.getPlatformSettings(), {
    desktopShortcutShow: 'CmdOrCtrl+1',
    desktopShortcutLater: 'CmdOrCtrl+2',
    desktopShortcutNotifications: 'CmdOrCtrl+3',
    desktopDiagnosticsEnabled: false,
    desktopDiagnosticsPerformance: false,
    desktopDiagnosticsSession: false,
    desktopDiagnosticsRoomState: false,
    desktopDiagnosticsOverlay: false,
    agentWidgetEntries: [],
    roomListCollapsed: false,
    tilingMode: 'auto',
    vimListKeys: 'auto',
    whatsNewSeenVersion: '',
  });
  assert.equal(store.getSettings().desktopShortcutNotifications, 'CmdOrCtrl+3');
});

test('settings store writes shared and desktop platform settings separately', () => {
  const storage = createMemoryStorage();
  const store = createLocalStorageSettingsStore(storage);

  store.setSettings({
    ...defaultSettings,
    themeId: 'aurora',
    desktopShortcutShow: 'CmdOrCtrl+1',
    desktopShortcutLater: 'CmdOrCtrl+2',
    desktopShortcutNotifications: 'CmdOrCtrl+3',
    desktopDiagnosticsEnabled: true,
    desktopDiagnosticsPerformance: true,
    desktopDiagnosticsSession: true,
    desktopDiagnosticsRoomState: true,
    desktopDiagnosticsOverlay: true,
  });

  const shared = storage.getObject('settings');
  const platform = storage.getObject('platformSettings');

  assert.equal(shared?.themeId, 'aurora');
  assert.equal(shared?.desktopShortcutShow, undefined);
  assert.deepEqual(platform, {
    desktopShortcutShow: 'CmdOrCtrl+1',
    desktopShortcutLater: 'CmdOrCtrl+2',
    desktopShortcutNotifications: 'CmdOrCtrl+3',
    desktopDiagnosticsEnabled: true,
    desktopDiagnosticsPerformance: true,
    desktopDiagnosticsSession: true,
    desktopDiagnosticsRoomState: true,
    desktopDiagnosticsOverlay: true,
    agentWidgetEntries: [],
    roomListCollapsed: false,
    tilingMode: 'auto',
    vimListKeys: 'auto',
    whatsNewSeenVersion: '',
  });
});

test('desktop diagnostic settings stay out of the shared settings payload', () => {
  const storage = createMemoryStorage();
  const store = createLocalStorageSettingsStore(storage);

  store.setSettings({
    ...defaultSettings,
    desktopDiagnosticsEnabled: true,
    desktopDiagnosticsRoomState: true,
  });

  const shared = storage.getObject('settings');
  const platform = storage.getObject('platformSettings');
  assert.equal(shared?.desktopDiagnosticsEnabled, undefined);
  assert.equal(shared?.desktopDiagnosticsRoomState, undefined);
  assert.equal(platform?.desktopDiagnosticsEnabled, true);
  assert.equal(platform?.desktopDiagnosticsRoomState, true);
});

test('shared settings persist a user-selected theme base color', () => {
  const storage = createMemoryStorage();
  const store = createLocalStorageSettingsStore(storage);

  store.setSettings({
    ...defaultSettings,
    themeBaseColor: '#5865f2',
  });

  const shared = storage.getObject('settings');
  const platform = storage.getObject('platformSettings');

  assert.equal(shared?.themeBaseColor, '#5865f2');
  assert.equal(platform?.themeBaseColor, undefined);
  assert.equal(store.getSharedSettings().themeBaseColor, '#5865f2');
});

test('message text tone defaults bright and persists only valid shared choices', () => {
  const storage = createMemoryStorage();
  const store = createLocalStorageSettingsStore(storage);

  assert.equal(store.getSharedSettings().messageTextTone, 'bright');
  store.setSettings({ ...defaultSettings, messageTextTone: 'soft' });
  assert.equal(storage.getObject('settings')?.messageTextTone, 'soft');
  assert.equal(storage.getObject('platformSettings')?.messageTextTone, undefined);

  const poisoned = createLocalStorageSettingsStore(
    createMemoryStorage({
      settings: JSON.stringify({ ...defaultSharedSettings, messageTextTone: 'blinding' }),
    })
  );
  assert.equal(poisoned.getSharedSettings().messageTextTone, 'bright');
});

test('invalid theme base colors are dropped instead of persisted', () => {
  const storage = createMemoryStorage();
  const store = createLocalStorageSettingsStore(storage);

  store.setSettings({
    ...defaultSettings,
    themeBaseColor: 'aabbcc',
  });

  const shared = storage.getObject('settings');
  assert.equal(shared?.themeBaseColor, undefined);
  assert.equal(store.getSharedSettings().themeBaseColor, undefined);

  const poisoned = createLocalStorageSettingsStore(
    createMemoryStorage({
      settings: JSON.stringify({
        ...defaultSharedSettings,
        themeBaseColor: 'red',
      }),
    })
  );
  assert.equal(poisoned.getSharedSettings().themeBaseColor, undefined);
});

test('splitSettings and mergeSettingsSnapshot round-trip known settings', () => {
  const settings = {
    ...defaultSettings,
    lightThemeId: 'paper',
    desktopShortcutShow: 'CmdOrCtrl+1',
  };

  assert.deepEqual(mergeSettingsSnapshot(splitSettings(settings)), settings);
});
