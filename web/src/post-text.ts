/** 帖子不再单独展示标题：旧帖的标题并到正文第一行，正文已含标题时不重复。规则与 App 的 Post.feedText 一致。 */
export function postText(title: unknown, content: unknown) {
  const head = String(title ?? '').trim(), body = String(content ?? '').trim();
  if (!head || body.startsWith(head)) return body;
  return body ? `${head}\n${body}` : head;
}
