/** Accept only an explicitly declared HTTP(S) endpoint. */
export function remoteAppUrl(value: string): string {
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new Error('Remote application URL must be an absolute HTTP(S) URL');
  }
  if (
    !['http:', 'https:'].includes(url.protocol) ||
    url.username ||
    url.password ||
    url.hash ||
    /[*,]/.test(url.hostname)
  )
    throw new Error(
      'Remote application URL must use HTTP(S), without credentials, fragments, or wildcards',
    );
  return url.href;
}
