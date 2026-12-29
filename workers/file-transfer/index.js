import { DurableObject } from 'cloudflare:workers';

const auth = 'https://jtvxrwybwvgpqobyhaoy.supabase.co/auth/v1/user';
const reject = status => new Response(null, { status });

export default {
  async fetch(request, env) {
    const path = new URL(request.url).pathname;
    if (path === '/health') return new Response('listen1-transfer-v2');
    const quota = path === '/quota' && request.method === 'GET';
    const ticket = path === '/v2/ticket' && request.method === 'POST';
    const web = path === '/v2/web';
    if (!quota && !ticket && !web && path !== '/v2') return reject(404);
    if ((ticket || web) && request.headers.get('Origin') !== new URL(request.url).origin) {
      return reject(403);
    }
    if (!quota && !ticket && request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') return reject(426);
    if (web) {
      // Only a short-lived ticket travels in the subprotocol, never a JWT.
      const protocols = request.headers.get('Sec-WebSocket-Protocol') ?? '';
      const match = /^l1ft, *t\.([a-f0-9-]{36})\.([a-f0-9-]{36})\.([0-9]|[1-5][0-9]|6[0-3])$/.exec(protocols);
      if (!match) return reject(400);
      const [, uid, token, channel] = match;
      return env.ROOMS.getByName(uid).fetch('https://relay/web', {
        headers: { Upgrade: 'websocket', 'X-Ticket': token, 'X-Lane': channel }
      });
    }
    const authorization = request.headers.get('Authorization');
    const apikey = request.headers.get('apikey');
    const room = request.headers.get('X-Room');
    const role = request.headers.get('X-Role');
    const lane = request.headers.get('X-Lane');
    const count = request.headers.get('X-Lanes');
    if (ticket && !/^(?:[1-9]|[1-5][0-9]|6[0-4])$/.test(count ?? '')) return reject(400);
    if (!quota && !ticket && !/^(?:[0-9]|[1-5][0-9]|6[0-3])$/.test(lane ?? '')) return reject(400);
    if (!authorization?.startsWith('Bearer ') || !apikey) return reject(401);
    if (!quota && (!/^[a-f0-9]{64}$/.test(room ?? '') || !['send','receive'].includes(role))) return reject(400);
    const user = await fetch(auth, {
      headers: { authorization, apikey }, redirect: 'manual', signal: AbortSignal.timeout(8000)
    });
    if (!user.ok) return reject(user.status >= 500 ? 503 : 401);
    const { id, is_anonymous, role: userRole } = await user.json();
    if (!id || is_anonymous || userRole !== 'authenticated') return reject(403);
    if (ticket) {
      const token = await env.ROOMS.getByName(id).issue(room, role, Number(count));
      if (!token) return reject(429);
      return Response.json({ ticket: 't.' + id + '.' + token },
        { headers: { 'Cache-Control': 'no-store' } });
    }
    if (quota) {
      const usage = await env.ROOMS.getByName('usage-v1').usage(0, 0);
      return Response.json(usage, { headers: { 'Cache-Control': 'no-store' } });
    }
    // Only the authenticated user id selects the object. No credentials in URLs or attachments.
    return env.ROOMS.getByName(id).fetch('https://relay/v2', {
      headers: { Upgrade: 'websocket', 'X-Room': room + ':' + lane, 'X-Role': role }
    });
  }
};

export class AccountRelay extends DurableObject {
  // Single internal counter, independent of user rooms. No file metadata.
  // Count a call to this counter too. Duration is a conservative estimate
  // using sender connection time, since actual hibernation is not observable.
  async usage(requests, milliseconds) {
    const day = new Date().toISOString().slice(0, 10);
    const previous = await this.ctx.storage.get('today');
    const sum = previous?.day === day ? previous : { day, units: 0, ms: 0 };
    sum.units += 20 + requests;
    sum.ms += milliseconds;
    await this.ctx.storage.put('today', sum);
    return { day, requests: Math.ceil(sum.units / 20), duration: sum.ms / 8000,
             requestLimit: 100000, durationLimit: 13000 };
  }

  report(units, ms = 0) {
    this.ctx.waitUntil(this.env.ROOMS.getByName('usage-v1').usage(units, ms)
      .catch(() => console.warn('usage unavailable')));
  }

  flush(ws, state) {
    const now = Date.now();
    // Exactly one sender meters wall time for this account, even after hibernation.
    this.report(state.units, state.meter ? now - state.since : 0);
    state.units = 0;
    state.since = now;
    ws.serializeAttachment(state);
  }

  // A browser cannot set arbitrary WebSocket headers. Authorize the batch
  // once over HTTPS and consume each allowed lane atomically in this object.
  async issue(room, role, count) {
    const token = crypto.randomUUID();
    const tickets = await this.ctx.storage.list({ prefix: 'ticket:', limit: 16 });
    if (tickets.size >= 16) return null;
    await this.ctx.storage.put('ticket:' + token, {
      room, role, count, used: [], expires: Date.now() + 30000
    });
    if (await this.ctx.storage.getAlarm() === null) {
      await this.ctx.storage.setAlarm(Date.now() + 60000);
    }
    this.report(20);
    return token;
  }

  async consume(token, lane) {
    return this.ctx.storage.transaction(async txn => {
      const key = 'ticket:' + token;
      const t = await txn.get(key);
      if (!t || t.expires <= Date.now() || lane >= t.count || t.used.includes(lane)) return null;
      t.used.push(lane);
      if (t.used.length === t.count) await txn.delete(key);
      else await txn.put(key, t);
      return { room: t.room + ':' + lane, role: t.role };
    });
  }

  async fetch(request) {
    let room = request.headers.get('X-Room');
    let role = request.headers.get('X-Role');
    const web = new URL(request.url).pathname === '/web';
    if (web) {
      const entry = await this.consume(request.headers.get('X-Ticket'), Number(request.headers.get('X-Lane')));
      if (!entry) return reject(403);
      ({ room, role } = entry);
    }
    const sockets = this.ctx.getWebSockets();
    const partners = this.ctx.getWebSockets(room);
    if (sockets.length >= 128 || partners.length >= 2 ||
        partners.some(ws => ws.deserializeAttachment().role === role)) return reject(409);
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server, [room]);
    const meter = role === 'send' && !sockets.some(ws => ws.deserializeAttachment().meter);
    server.serializeAttachment({ role, room, meter, started: Date.now(), since: Date.now(), units: 20 });
    if (partners.length === 1) {
      partners[0].send('ready');
      server.send('ready');
    }
    if (await this.ctx.storage.getAlarm() === null) {
      await this.ctx.storage.setAlarm(Date.now() + 60000);
    }
    return new Response(null, {
      status: 101, webSocket: client,
      headers: web ? { 'Sec-WebSocket-Protocol': 'l1ft' } : {}
    });
  }

  webSocketMessage(ws, data) {
    const state = ws.deserializeAttachment();
    const { room, role } = state;
    state.units++;
    if (state.units >= 400) this.flush(ws, state);
    else ws.serializeAttachment(state);
    const peer = this.ctx.getWebSockets(room).find(other => other !== ws);
    if (!peer || !(data instanceof ArrayBuffer) || data.byteLength < 20 ||
        data.byteLength > (role === 'send' ? 262144 + 20 : 20)) {
      this.closeRoom(ws);
      return;
    }
    peer.send(data);
  }

  closeRoom(ws) {
    const state = ws.deserializeAttachment();
    if (state.ended) return;
    const metered = state.meter;
    state.ended = true;
    this.flush(ws, state);
    if (metered) {
      state.meter = false;
      ws.serializeAttachment(state);
      for (const candidate of this.ctx.getWebSockets()) {
        const other = candidate.deserializeAttachment();
        if (other.ended || other.role !== 'send' || candidate.readyState !== 1) continue;
        candidate.serializeAttachment({ ...other, meter: true, since: Date.now() });
        break;
      }
    }
    for (const socket of this.ctx.getWebSockets(state.room)) {
      socket.close(1000, 'ended');
    }
  }

  webSocketClose(ws) { this.closeRoom(ws); }
  webSocketError(ws) { this.closeRoom(ws); }

  async alarm() {
    this.report(20);
    const sockets = this.ctx.getWebSockets();
    for (const ws of sockets) {
      const { started, room } = ws.deserializeAttachment();
      if (Date.now() - started > 7200000 ||
          (this.ctx.getWebSockets(room).length < 2 && Date.now() - started > 45000)) {
        this.closeRoom(ws);
      }
    }
    const tickets = await this.ctx.storage.list({ prefix: 'ticket:' });
    const expired = [...tickets].filter(([, t]) => t.expires <= Date.now()).map(([key]) => key);
    if (expired.length) await this.ctx.storage.delete(expired);
    if (sockets.length || tickets.size > expired.length) {
      await this.ctx.storage.setAlarm(Date.now() + 60000);
    }
  }
}
