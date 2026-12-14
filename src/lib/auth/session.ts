import { cookies } from 'next/headers';
import { env } from '@/lib/env';
import {
  signSessionToken,
  verifySessionToken,
  SESSION_TTL_SECONDS,
  type SessionPayload,
} from '@/lib/auth/token';

export type { SessionPayload } from '@/lib/auth/token';

export function createSessionToken(payload: SessionPayload): Promise<string> {
  return signSessionToken(payload, env.AUTH_SECRET);
}

export async function readSession(): Promise<SessionPayload | null> {
  const store = await cookies();
  const token = store.get(env.AUTH_COOKIE_NAME)?.value;
  if (!token) return null;
  return verifySessionToken(token, env.AUTH_SECRET);
}

/**
 * Cookie 的 Secure 属性由 COOKIE_SECURE 显式控制，未设置时沿用旧的 NODE_ENV 行为。
 * HTTP 反代部署（无 HTTPS）必须设 COOKIE_SECURE=false，否则浏览器会丢弃 Secure Cookie，
 * 导致登录态无法保存、反复跳回登录页。
 */
function resolveCookieSecure(): boolean {
  if (process.env.COOKIE_SECURE === 'true') return true;
  if (process.env.COOKIE_SECURE === 'false') return false;
  return process.env.NODE_ENV === 'production';
}

export const sessionCookieOptions = {
  httpOnly: true,
  sameSite: 'lax' as const,
  secure: resolveCookieSecure(),
  path: '/',
  maxAge: SESSION_TTL_SECONDS,
};

export async function setSessionCookie(payload: SessionPayload): Promise<void> {
  const token = await createSessionToken(payload);
  const store = await cookies();
  store.set(env.AUTH_COOKIE_NAME, token, sessionCookieOptions);
}

export async function clearSessionCookie(): Promise<void> {
  const store = await cookies();
  store.delete(env.AUTH_COOKIE_NAME);
}
