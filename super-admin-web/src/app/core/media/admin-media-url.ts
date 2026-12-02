export function adminMediaUrl(value: string | null | undefined): string | null {
  const url = value?.trim();
  if (!url || /[\u0000-\u001f\u007f\\]/.test(url)) return null;

  if (/^\/?(?:api\/)?uploads\/[\w.-]+(?:[?#].*)?$/.test(url)) {
    const path = url.startsWith('/') ? url : `/${url}`;
    const filename = path.split(/[?#]/, 1)[0].split('/').pop();
    if (filename?.startsWith('.')) return null;
    return path.startsWith('/api/') ? path : `/api${path}`;
  }

  if (!/^https:\/\//i.test(url)) return null;
  try {
    const parsed = new URL(url);
    return parsed.username || parsed.password ? null : parsed.href;
  } catch {
    return null;
  }
}
