/**
 * Desktop OAuth 2.0 / OIDC / MAS login and account-management IPC owner.
 *
 * All OAuth discovery, Dynamic Client Registration, PKCE, loopback callback
 * handling, token exchange, and token storage live in Rust Core / Tauri host.
 * Authorization codes and tokens never cross IPC into the renderer.
 */

import { getSettings } from '../../../state/settings';
import { recordSignInOutcome } from '../../../state/signInNotice';
import { invokeDesktopWithAvailability } from '../../../utils/desktop';
import { recordDesktopDiagnostic } from '../../../utils/desktopDiagnostics';
import type { NativeLoginResponse } from './loginUtil';

export type OAuthSessionAuthKind = 'oauth' | 'matrix' | 'none';

export type MatrixSessionAuthInfoDto = {
  authKind: OAuthSessionAuthKind;
  accountManagementUrl?: string | null;
};

export type OAuthAccountManagementAction =
  'profile' | 'devices' | 'device_view' | 'device_delete' | 'deactivate';

export class OAuthLoginError extends Error {
  readonly code: string;
  readonly diagnosticId?: string;
  readonly cancelled: boolean;

  constructor(code: string, message: string, diagnosticId?: string) {
    super(message);
    this.name = 'OAuthLoginError';
    this.code = code;
    this.diagnosticId = diagnosticId;
    this.cancelled = diagnosticId === 'oauth-login-cancelled';
  }
}

type NativeCommandErrorShape = {
  code?: unknown;
  message?: unknown;
  diagnosticId?: unknown;
};

const mapOAuthError = (error: unknown): OAuthLoginError => {
  if (error instanceof OAuthLoginError) return error;
  if (typeof error === 'object' && error !== null) {
    const e = error as NativeCommandErrorShape;
    const code = typeof e.code === 'string' ? e.code : 'Unknown';
    const diagnosticId = typeof e.diagnosticId === 'string' ? e.diagnosticId : undefined;
    if (diagnosticId === 'oauth-login-cancelled') {
      return new OAuthLoginError(code, 'Sign-in was cancelled.', diagnosticId);
    }
    if (diagnosticId === 'oauth-login-timeout') {
      return new OAuthLoginError(
        code,
        'Sign-in timed out waiting for your browser. Please try again.',
        diagnosticId
      );
    }
    if (diagnosticId === 'oauth-registration-failed') {
      return new OAuthLoginError(
        code,
        'This server did not accept automatic client registration for Synara.',
        diagnosticId
      );
    }
    if (code === 'SlidingSyncUnsupported') {
      return new OAuthLoginError(
        code,
        'This server does not support simplified sliding sync (MSC4186), which Synara requires.',
        diagnosticId
      );
    }
    const message =
      typeof e.message === 'string' && e.message.trim()
        ? e.message
        : 'Could not complete browser sign-in. Please try again.';
    return new OAuthLoginError(code, message, diagnosticId);
  }
  if (error instanceof Error) {
    return new OAuthLoginError('Unknown', error.message);
  }
  return new OAuthLoginError('Unknown', 'Could not complete browser sign-in.');
};

type RawOAuthLoginOutcome = {
  userId?: unknown;
  deviceId?: unknown;
  homeserverUrl?: unknown;
  replacedLeftoverStore?: unknown;
};

/** Start and await a native desktop OAuth 2.0 loopback browser sign-in. */
export const loginWithOAuthNative = async (homeserverUrl: string): Promise<NativeLoginResponse> => {
  try {
    const settings = getSettings();
    const result = await invokeDesktopWithAvailability<RawOAuthLoginOutcome>('matrix_login_oauth', {
      homeserverUrl,
      indexedMessageSearch: settings.indexedMessageSearch,
      excludeUnverifiedDevices: settings.excludeUnverifiedDevices,
    });
    if (!result.available || !result.value) {
      throw new OAuthLoginError('Unknown', 'Native browser sign-in is unavailable.');
    }
    const { userId, deviceId, homeserverUrl: hsUrl, replacedLeftoverStore } = result.value;
    if (typeof userId !== 'string' || typeof deviceId !== 'string' || typeof hsUrl !== 'string') {
      throw new OAuthLoginError('Unknown', 'Native browser sign-in returned an invalid identity.');
    }
    recordSignInOutcome(replacedLeftoverStore === true);
    return {
      native: true,
      identity: {
        userId,
        deviceId,
        homeserverUrl: hsUrl,
      },
    };
  } catch (error) {
    const mapped = mapOAuthError(error);
    if (!mapped.cancelled) {
      recordDesktopDiagnostic(
        `matrix_login_oauth failed: ${mapped.diagnosticId ?? 'oauth-login-unknown'}`
      );
    }
    throw mapped;
  }
};

/** Cancel an in-flight native desktop OAuth 2.0 loopback browser sign-in. */
export const cancelOAuthLoginNative = async (): Promise<boolean> => {
  try {
    const result = await invokeDesktopWithAvailability<boolean>('matrix_oauth_login_cancel');
    return result.available && result.value === true;
  } catch {
    return false;
  }
};

/** Read whether the current session uses OAuth 2.0 / MAS and its portal URL. */
export const getSessionAuthInfoNative = async (): Promise<MatrixSessionAuthInfoDto> => {
  try {
    const result = await invokeDesktopWithAvailability<MatrixSessionAuthInfoDto>(
      'matrix_session_auth_info'
    );
    if (result.available && result.value) {
      return result.value;
    }
  } catch {
    // Fall back to non-OAuth default when running outside the desktop shell.
  }
  return { authKind: 'none', accountManagementUrl: null };
};

/** Resolve a validated HTTPS MAS account-management portal URL for an action. */
export const getAccountManagementUrlNative = async (
  action?: OAuthAccountManagementAction,
  deviceId?: string
): Promise<string | null> => {
  try {
    const result = await invokeDesktopWithAvailability<string | null>(
      'matrix_account_management_url',
      {
        action: action ?? null,
        deviceId: deviceId ?? null,
      }
    );
    if (
      result.available &&
      typeof result.value === 'string' &&
      result.value.startsWith('https://')
    ) {
      return result.value;
    }
  } catch {
    // Unavailable or unsupported.
  }
  return null;
};
