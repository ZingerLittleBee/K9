import { randomUUID } from "node:crypto";
import {
  chmodSync,
  closeSync,
  fsyncSync,
  mkdirSync,
  openSync,
  readFileSync,
  renameSync,
  rmdirSync,
  statSync,
  unlinkSync,
  writeFileSync,
  writeSync,
} from "node:fs";
import { basename, dirname, join } from "node:path";
import type { AuthOperationOptions, Credential, CredentialInfo, CredentialStore } from "@earendil-works/pi-ai";
import { AUTH_PATH, INSTALLATION_ID_PATH, collapseHome } from "./paths";

const LOCK_STALE_MS = 30_000;
const LOCK_WAIT_MS = 60_000;
const LOCK_MIN_DELAY_MS = 10;
const LOCK_MAX_DELAY_MS = 500;
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const JWT_PATTERN = /eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]+/g;
const OPENAI_PROFILE_CLAIM = "https://api.openai.com/profile";

type CredentialMap = Record<string, Credential>;

export interface CredentialSummary {
  signed_in: boolean;
  expires_at: string | null;
  account: string | null;
  problem: string | null;
}

export interface CredentialPeek {
  credential: Credential | undefined;
  problem: string | null;
}

function isMissing(error: unknown): boolean {
  return (error as NodeJS.ErrnoException | null)?.code === "ENOENT";
}

function isCredential(value: unknown): value is Credential {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value) && typeof (value as Credential).type === "string";
}

export class FileCredentialStore implements CredentialStore {
  private chain: Promise<unknown> = Promise.resolve();

  constructor(private readonly path: string) {}

  async read(providerId: string, options?: AuthOperationOptions): Promise<Credential | undefined> {
    options?.signal?.throwIfAborted();
    return this.entry(this.load(), providerId);
  }

  async list(options?: AuthOperationOptions): Promise<readonly CredentialInfo[]> {
    options?.signal?.throwIfAborted();
    return Object.entries(this.load())
      .filter(([, credential]) => isCredential(credential))
      .map(([providerId, credential]) => ({ providerId, type: credential.type }));
  }

  modify(
    providerId: string,
    fn: (current: Credential | undefined) => Promise<Credential | undefined>,
    options?: AuthOperationOptions
  ): Promise<Credential | undefined> {
    return this.exclusive(async () => {
      const all = this.load();
      const current = this.entry(all, providerId);
      const next = await fn(current);
      if (next === undefined) {
        return current;
      }
      all[providerId] = next;
      this.save(all);
      return next;
    }, options?.signal);
  }

  delete(providerId: string, options?: AuthOperationOptions): Promise<void> {
    return this.exclusive(async () => {
      const all = this.load();
      if (!Object.hasOwn(all, providerId)) {
        return;
      }
      delete all[providerId];
      this.save(all);
    }, options?.signal);
  }

  peekSync(providerId: string): CredentialPeek {
    try {
      return { credential: this.entry(this.load(), providerId), problem: null };
    } catch (error) {
      return { credential: undefined, problem: error instanceof Error ? error.message : String(error) };
    }
  }

  problemSync(): string | null {
    try {
      this.load();
      return null;
    } catch (error) {
      return error instanceof Error ? error.message : String(error);
    }
  }

  allSync(): Credential[] {
    try {
      return Object.values(this.load()).filter(isCredential);
    } catch {
      return [];
    }
  }

  private entry(all: CredentialMap, providerId: string): Credential | undefined {
    if (!Object.hasOwn(all, providerId)) {
      return undefined;
    }
    const credential = all[providerId];
    return isCredential(credential) ? credential : undefined;
  }

  private exclusive<T>(task: () => Promise<T>, signal?: AbortSignal): Promise<T> {
    const run = this.chain
      .catch(() => undefined)
      .then(async () => {
        const release = await this.lock(signal);
        try {
          return await task();
        } finally {
          release();
        }
      });
    this.chain = run.catch(() => undefined);
    return run;
  }

  private async lock(signal?: AbortSignal): Promise<() => void> {
    const dir = `${this.path}.lock`;
    mkdirSync(dirname(this.path), { recursive: true });
    const deadline = Date.now() + LOCK_WAIT_MS;
    for (let delay = LOCK_MIN_DELAY_MS; ; delay = Math.min(delay * 2, LOCK_MAX_DELAY_MS)) {
      signal?.throwIfAborted();
      try {
        mkdirSync(dir);
        return () => {
          try {
            rmdirSync(dir);
          } catch {}
        };
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code !== "EEXIST") {
          throw error;
        }
      }
      try {
        if (Date.now() - statSync(dir).mtimeMs > LOCK_STALE_MS) {
          rmdirSync(dir);
          continue;
        }
      } catch {}
      if (Date.now() > deadline) {
        throw new Error(`Timed out waiting for the lock on ${this.path}`);
      }
      await Bun.sleep(delay);
    }
  }

  private load(): CredentialMap {
    const shown = collapseHome(this.path);
    let text: string;
    try {
      text = readFileSync(this.path, "utf8");
    } catch (error) {
      if (isMissing(error)) {
        return {};
      }
      const code = (error as NodeJS.ErrnoException | null)?.code;
      throw new Error(`${shown} could not be read${code ? ` (${code})` : ""}. Fix or delete it, then sign in again`);
    }
    let parsed: unknown;
    try {
      parsed = JSON.parse(text);
    } catch {
      throw new Error(`${shown} is not valid JSON. Fix or delete it, then sign in again`);
    }
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      throw new Error(`${shown} must hold a JSON object. Fix or delete it, then sign in again`);
    }
    return parsed as CredentialMap;
  }

  private save(all: CredentialMap): void {
    const dir = dirname(this.path);
    mkdirSync(dir, { recursive: true });
    const tempPath = join(dir, `.${basename(this.path)}.${process.pid}.${Date.now()}.tmp`);
    try {
      const fd = openSync(tempPath, "wx", 0o600);
      try {
        writeSync(fd, `${JSON.stringify(all, null, 2)}\n`);
        fsyncSync(fd);
      } finally {
        closeSync(fd);
      }
      chmodSync(tempPath, 0o600);
      renameSync(tempPath, this.path);
    } catch (error) {
      try {
        unlinkSync(tempPath);
      } catch {}
      throw error;
    }
  }
}

export const credentialStore = new FileCredentialStore(AUTH_PATH);

function tokenAccount(token: unknown): string | null {
  if (typeof token !== "string") {
    return null;
  }
  try {
    const parts = token.split(".");
    if (parts.length < 2) {
      return null;
    }
    const payload = JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8")) as Record<string, unknown>;
    const profile = payload[OPENAI_PROFILE_CLAIM];
    const profileEmail =
      profile && typeof profile === "object" ? (profile as Record<string, unknown>).email : undefined;
    const email = typeof profileEmail === "string" && profileEmail ? profileEmail : payload.email;
    return typeof email === "string" && email ? email : null;
  } catch {
    return null;
  }
}

export function credentialSummarySync(piProviderId: string): CredentialSummary {
  const { credential, problem } = credentialStore.peekSync(piProviderId);
  if (!credential) {
    return { signed_in: false, expires_at: null, account: null, problem };
  }
  if (credential.type !== "oauth") {
    return { signed_in: true, expires_at: null, account: null, problem: null };
  }
  const expires = Number(credential.expires);
  return {
    signed_in: true,
    expires_at: Number.isFinite(expires) && expires > 0 ? new Date(expires).toISOString() : null,
    account: tokenAccount(credential.access),
    problem: null,
  };
}

export function redactCredentials(text: string): string {
  let out = text;
  for (const credential of credentialStore.allSync()) {
    const values =
      credential.type === "oauth" ? [credential.access, credential.refresh] : [credential.key];
    for (const value of values) {
      if (typeof value === "string" && value.length >= 8) {
        out = out.split(value).join("[redacted]");
      }
    }
  }
  return out.replace(JWT_PATTERN, "[redacted]");
}

function storedInstallationId(): { id: string | null; exists: boolean } {
  try {
    const stored = readFileSync(INSTALLATION_ID_PATH, "utf8").trim();
    return { id: UUID_PATTERN.test(stored) ? stored.toLowerCase() : null, exists: true };
  } catch (error) {
    if (isMissing(error)) {
      return { id: null, exists: false };
    }
    throw error;
  }
}

export function installationId(): string {
  const stored = storedInstallationId();
  if (stored.id) {
    return stored.id;
  }
  const id = randomUUID();
  mkdirSync(dirname(INSTALLATION_ID_PATH), { recursive: true });
  try {
    writeFileSync(INSTALLATION_ID_PATH, `${id}\n`, {
      encoding: "utf8",
      mode: 0o600,
      flag: stored.exists ? "w" : "wx",
    });
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "EEXIST") {
      throw error;
    }
    const raced = storedInstallationId();
    if (raced.id) {
      return raced.id;
    }
    writeFileSync(INSTALLATION_ID_PATH, `${id}\n`, { encoding: "utf8", mode: 0o600 });
  }
  chmodSync(INSTALLATION_ID_PATH, 0o600);
  return id;
}
