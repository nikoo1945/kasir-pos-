import { createClient } from '@supabase/supabase-js';
import { createHmac, timingSafeEqual } from 'node:crypto';
import { NextRequest, NextResponse } from 'next/server';

export const runtime = 'nodejs';
const COOKIE_NAME = 'pos_session';
const SESSION_SECONDS = 60 * 60 * 24 * 7;

type RouteContext = { params: Promise<{ action: string }> };

function env(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`Environment variable ${name} belum diatur.`);
  return value;
}

function safeEqual(a: string, b: string): boolean {
  const left = Buffer.from(a);
  const right = Buffer.from(b);
  return left.length === right.length && timingSafeEqual(left, right);
}

function signSession(expiry: string): string {
  return createHmac('sha256', env('POS_SESSION_SECRET')).update(expiry).digest('hex');
}

function hasValidSession(request: NextRequest): boolean {
  try {
    const raw = request.cookies.get(COOKIE_NAME)?.value;
    if (!raw) return false;
    const [expiry, signature] = raw.split('.');
    if (!expiry || !signature || Number(expiry) <= Math.floor(Date.now() / 1000)) return false;
    return safeEqual(signature, signSession(expiry));
  } catch {
    return false;
  }
}

function db() {
  return createClient(env('NEXT_PUBLIC_SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), {
    auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
  });
}

export async function GET(request: NextRequest, context: RouteContext) {
  const { action } = await context.params;
  if (action !== 'getPublicData') return NextResponse.json({ error: 'Endpoint tidak ditemukan.' }, { status: 404 });
  if (!hasValidSession(request)) return NextResponse.json({ error: 'PIN diperlukan.' }, { status: 401 });
  try {
    const { data, error } = await db().rpc('pos_get_public_data');
    if (error) throw error;
    return NextResponse.json(data);
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Gagal membaca database.';
    return NextResponse.json({ ok: false, error: message }, { status: 500 });
  }
}

export async function POST(request: NextRequest, context: RouteContext) {
  const { action } = await context.params;
  let body: Record<string, unknown> = {};
  try { body = await request.json(); } catch { /* body kosong */ }

  if (action === 'login') {
    try {
      const configuredPin = env('POS_ACCESS_PIN');
      const suppliedPin = String(body.pin ?? '');
      if (!safeEqual(suppliedPin, configuredPin)) {
        return NextResponse.json({ error: 'PIN salah.' }, { status: 401 });
      }
      const expiry = String(Math.floor(Date.now() / 1000) + SESSION_SECONDS);
      const response = NextResponse.json({ ok: true });
      response.cookies.set(COOKIE_NAME, `${expiry}.${signSession(expiry)}`, {
        httpOnly: true, secure: process.env.NODE_ENV === 'production', sameSite: 'strict',
        path: '/', maxAge: SESSION_SECONDS,
      });
      return response;
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Login gagal.';
      return NextResponse.json({ error: message }, { status: 503 });
    }
  }

  if (!hasValidSession(request)) return NextResponse.json({ error: 'PIN diperlukan.' }, { status: 401 });

  const rpcByAction: Record<string, string> = {
    checkout: 'pos_checkout',
    adjustStock: 'pos_adjust_stock',
    updateOrderStatus: 'pos_update_order_status',
    cancelOrder: 'pos_cancel_order',
    startShift: 'pos_start_shift',
    endShift: 'pos_end_shift',
    saveProduct: 'pos_save_product',
    deleteProduct: 'pos_delete_product',
  };
  const rpc = rpcByAction[action];
  if (!rpc) return NextResponse.json({ error: 'Aksi tidak dikenal.' }, { status: 404 });

  try {
    const { data, error } = await db().rpc(rpc, { p_payload: body });
    if (error) throw error;
    return NextResponse.json(data);
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Operasi database gagal.';
    return NextResponse.json({ ok: false, error: message });
  }
}
