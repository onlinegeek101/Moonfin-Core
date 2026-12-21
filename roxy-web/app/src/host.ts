// The app's web UI mode bridge (window.roxyHost), when running inside the
// Moonfin/Roxy app. Absent in a plain browser or a home-screen PWA.
export interface RoxyHost {
  version: number;
  serverUrl: string;
  accessToken: string | null;
  userId: string | null;
  deviceId: string;
  platform: string;
  onBack: null | (() => boolean);
  post(message: Record<string, unknown>): Promise<unknown>;
}

export const host: RoxyHost | undefined = (window as any).roxyHost;

export function onHostEvent(fn: (detail: any) => void) {
  window.addEventListener('roxyhost', (e) => fn((e as CustomEvent).detail));
}
