/** Small fakes for the tests: a scripted fetch and an in-memory Firestore. */
import { Http } from '../src/types';

export interface Call {
  url: string;
  method: string;
  headers: Record<string, string>;
  body?: string;
}

/** A fetch that answers from [routes] (first match wins) and records each call. */
export function fakeHttp(routes: Array<{ match: (c: Call) => boolean; status?: number; json?: unknown; text?: string }>): { http: Http; calls: Call[] } {
  const calls: Call[] = [];
  const http: Http = async (url, init) => {
    const h: Record<string, string> = {};
    const raw = (init?.headers ?? {}) as Record<string, string>;
    for (const k of Object.keys(raw)) h[k.toLowerCase()] = raw[k];
    const call: Call = { url, method: init?.method ?? 'GET', headers: h, body: typeof init?.body === 'string' ? init.body : undefined };
    calls.push(call);
    const r = routes.find((x) => x.match(call));
    if (!r) return new Response('{"message":"no route"}', { status: 599 });
    const body = r.text ?? (r.json === undefined ? '' : JSON.stringify(r.json));
    return new Response(body, { status: r.status ?? 200, headers: { 'Content-Type': 'application/json' } });
  };
  return { http, calls };
}

type Data = Record<string, unknown>;

/** Just enough of firebase-admin's Firestore for store.ts. */
export class FakeDb {
  readonly docs = new Map<string, Data>();
  private n = 0;

  collection(name: string) {
    // eslint-disable-next-line @typescript-eslint/no-this-alias
    const db = this;
    const where: Array<[string, unknown]> = [];
    let limit = Number.POSITIVE_INFINITY;
    let after: string | undefined;
    // In id order, as Firestore returns an equality query ordered by document id.
    const coll = {
      doc: (id?: string) => db.ref(name, id ?? `AutoId${String(++db.n).padStart(14, '0')}`),
      where(field: string, _op: string, value: unknown) {
        where.push([field, value]);
        return coll;
      },
      orderBy() {
        return coll;
      },
      limit(n: number) {
        limit = n;
        return coll;
      },
      startAfter(id: string) {
        after = id;
        return coll;
      },
      async get() {
        const hits = [...db.docs.entries()]
          .filter(([k, v]) => k.startsWith(`${name}/`) && where.every(([f, x]) => v[f] === x))
          .map(([k, v]) => ({ id: k.split('/')[1], data: () => v }))
          .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
          .filter((d) => after === undefined || d.id > after)
          .slice(0, limit);
        return { empty: hits.length === 0, size: hits.length, docs: hits };
      },
    };
    return coll;
  }

  ref(coll: string, id: string) {
    const path = `${coll}/${id}`;
    const docs = this.docs;
    return {
      id,
      path,
      async get() {
        const d = docs.get(path);
        return { exists: !!d, data: () => (d ? { ...d } : undefined) };
      },
      async set(data: Data, opts?: { merge?: boolean }) {
        docs.set(path, opts?.merge ? { ...(docs.get(path) ?? {}), ...data } : { ...data });
      },
      async create(data: Data) {
        if (docs.has(path)) throw new Error('already exists');
        docs.set(path, { ...data });
      },
      async update(data: Data) {
        if (!docs.has(path)) throw new Error('not found');
        docs.set(path, { ...docs.get(path), ...data });
      },
    };
  }

  async runTransaction<T>(fn: (t: unknown) => Promise<T>): Promise<T> {
    type Ref = ReturnType<FakeDb['ref']>;
    const t = {
      get: (r: Ref) => r.get(),
      set: (r: Ref, d: Data, o?: { merge?: boolean }) => void r.set(d, o),
      update: (r: Ref, d: Data) => void r.update(d),
    };
    return fn(t);
  }
}
