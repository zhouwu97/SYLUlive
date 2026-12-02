import { beforeEach, describe, expect, it, vi } from "vitest";
import {
  ApiError,
  beginAuthTransition,
  captureAuthSession,
  errorText,
  request,
  requestBlob,
  setAuthSession,
  uploadVariantURL,
  write,
} from "./api";

function jsonResponse(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

type FetchCall = {
  path: string;
  method: string;
  accept?: string;
  authTransport?: string;
  credentials?: RequestCredentials;
  signal?: AbortSignal | null;
};

beforeEach(() => {
  // 每个用例从干净世代开始，避免上一个用例的 abort 影响断言。
  beginAuthTransition();
  vi.unstubAllGlobals();
});

it("连接失败给出中文恢复提示，保留接口与程序错误的原始说明", () => {
  for (const message of ["Failed to fetch", "Load failed", "NetworkError when attempting to fetch resource."]) {
    expect(errorText(new TypeError(message))).toBe("暂时无法连接服务器，请检查网络后重试。");
  }
  expect(errorText(new ApiError(403, "forbidden", "没有访问权限"))).toBe("没有访问权限");
  expect(errorText(new TypeError("Cannot read properties of undefined"))).toBe("Cannot read properties of undefined");
  expect(errorText(new DOMException("操作已取消", "AbortError"))).toBe("操作已取消");
});

it("网关没有返回业务说明时给出恢复提示，保留服务端明确的错误", async () => {
  vi.stubGlobal('fetch', vi.fn()
    .mockResolvedValueOnce(new Response('Bad Gateway', {status: 502, headers: {'content-type': 'text/plain'}}))
    .mockResolvedValueOnce(jsonResponse({message: '当前服务正在维护，请稍后再试'}, 503)));
  await expect(request('/api/posts')).rejects.toMatchObject({status: 502, message: '服务器暂时不可用，请稍后重试。（502）'});
  await expect(request('/api/posts')).rejects.toMatchObject({status: 503, message: '当前服务正在维护，请稍后再试'});
});

it("多步操作的会话检查覆盖 A → B → A 与退出转换", () => {
  setAuthSession(1);
  const first = captureAuthSession();
  expect(first()).toBe(true);
  setAuthSession(2); setAuthSession(1);
  expect(first()).toBe(false);
  const second = captureAuthSession();
  beginAuthTransition();
  expect(second()).toBe(false);
});

function stubFetch(handlers: Array<(call: FetchCall) => Response | Promise<Response>>) {
  const calls: FetchCall[] = [];
  let index = 0;
  vi.stubGlobal(
    "fetch",
    async (input: unknown, init: RequestInit = {}) => {
      const path = typeof input === "string" ? input : String(input);
      const call: FetchCall = {
        path,
        method: String(init.method || "GET"),
        accept: new Headers(init.headers).get("accept") || "",
        authTransport: new Headers(init.headers).get("X-Auth-Transport") || "",
        credentials: init.credentials,
        signal: init.signal,
      };
      calls.push(call);
      const handler = handlers[index++];
      if (!handler) throw new Error(`未预期的请求: ${call.method} ${path}`);
      return handler(call);
    },
  );
  return calls;
}

it("读请求遇到 401 时刷新会话后重放一次", async () => {
  setAuthSession(1);
  const calls = stubFetch([
    () => jsonResponse({ message: "未登录" }, 401),
    () => new Response(null, { status: 204 }),
    () => jsonResponse({ id: 7 }),
  ]);
  await expect(request<{ id: number }>("/api/posts")).resolves.toEqual({ id: 7 });
  expect(calls.map((call) => call.path)).toEqual([
    "/api/posts",
    "/api/refresh",
    "/api/posts",
  ]);
  expect(calls.every((call) => call.authTransport === "cookie")).toBe(true);
  expect(calls.every((call) => call.credentials === "same-origin")).toBe(true);
});

it("浏览器登录始终使用 Cookie 传输，调用方不能覆盖为 Bearer", async () => {
  const calls = stubFetch([() => jsonResponse({ user: { id: 1 } })]);
  await request("/api/login", {
    method: "POST",
    headers: { "X-Auth-Transport": "bearer" },
    body: JSON.stringify({ account: "test@example.com", password: "test-password" }),
  });
  expect(calls[0].authTransport).toBe("cookie");
  expect(calls[0].credentials).toBe("same-origin");
});

it("写请求遇到 401 不自动重放，避免跨账号执行非幂等操作", async () => {
  setAuthSession(1);
  const calls = stubFetch([() => jsonResponse({ message: "未登录" }, 401)]);
  await expect(write("/api/posts", { title: "投稿" })).rejects.toMatchObject({
    status: 401,
  });
  expect(calls.map((call) => call.path)).toEqual(["/api/posts"]);
});

it("刷新完成前切号，旧请求不得用新账号会话重放", async () => {
  setAuthSession(1);
  let resolveRefresh!: () => void;
  const calls = stubFetch([
    () => jsonResponse({ message: "未登录" }, 401),
    () =>
      new Promise<Response>((resolve) => {
        resolveRefresh = () => resolve(new Response(null, { status: 204 }));
      }),
    () => jsonResponse({ id: 7 }),
  ]);
  const pending = request<{ id: number }>("/api/posts");
  await vi.waitFor(() => expect(calls.length).toBe(2));
  setAuthSession(2);
  resolveRefresh();
  await expect(pending).rejects.toBeInstanceOf(ApiError);
  await expect(pending).rejects.toMatchObject({ status: 409, code: "auth_session_changed" });
  expect(calls.map((call) => call.path)).toEqual(["/api/posts", "/api/refresh"]);
  expect(calls[1].signal?.aborted).toBe(true);
});

it("刷新后的重放响应晚于切号时不能交给调用方", async () => {
  setAuthSession(1);
  let resolveReplay!: (response: Response) => void;
  const calls = stubFetch([
    () => jsonResponse({}, 401),
    () => new Response(null, { status: 204 }),
    () => new Promise<Response>((resolve) => { resolveReplay = resolve; }),
  ]);
  const pending = request("/api/posts");
  await vi.waitFor(() => expect(calls).toHaveLength(3));
  setAuthSession(2);
  resolveReplay(jsonResponse({ private: "old-account" }));
  await expect(pending).rejects.toMatchObject({ code: "auth_session_changed" });
});

it.each(["json", "blob"] as const)("读取 %s 响应体期间切号时丢弃旧账号数据", async (kind) => {
  setAuthSession(1);
  let resolveBody!: (value: any) => void;
  const response = jsonResponse({});
  const readBody = vi.spyOn(response, kind).mockImplementation(() => new Promise<any>((resolve) => { resolveBody = resolve; }));
  stubFetch([() => response]);
  const pending = kind === "json" ? request("/api/user/profile") : requestBlob("/api/emoji/favorites/1/file");
  await vi.waitFor(() => expect(readBody).toHaveBeenCalledOnce());
  setAuthSession(2);
  resolveBody(kind === "json" ? { private: "old-account" } : new Blob(["old-account"]));
  await expect(pending).rejects.toMatchObject({ code: "auth_session_changed" });
});

it("刷新网络失败可重试且不会产生未处理的拒绝", async () => {
  setAuthSession(1);
  const offline = new TypeError("Network unavailable");
  stubFetch([
    () => jsonResponse({}, 401),
    () => Promise.reject(offline),
    () => jsonResponse({}, 401),
    () => new Response(null, { status: 204 }),
    () => jsonResponse({ ok: true }),
  ]);
  await expect(request("/api/posts")).rejects.toBe(offline);
  await expect(request("/api/posts")).resolves.toEqual({ ok: true });
});

it("切号或退出会中止在途请求", async () => {
  setAuthSession(1);
  let abortSignal: AbortSignal | undefined;
  vi.stubGlobal(
    "fetch",
    (_input: unknown, init: RequestInit = {}) =>
      new Promise<Response>((_resolve, reject) => {
        abortSignal = init.signal ?? undefined;
        init.signal?.addEventListener("abort", () =>
          reject(new DOMException("Aborted", "AbortError")),
        );
      }),
  );
  const pending = write("/api/posts", { title: "投稿" });
  await vi.waitFor(() => expect(abortSignal).toBeDefined());
  beginAuthTransition();
  await expect(pending).rejects.toBeInstanceOf(Error);
  expect(abortSignal?.aborted).toBe(true);
});

it("刷新失败后不会留下长期占用的刷新状态", async () => {
  setAuthSession(1);
  const calls = stubFetch([
    () => jsonResponse({ message: "未登录" }, 401),
    () => jsonResponse({ message: "刷新失败" }, 500),
    () => jsonResponse({ message: "未登录" }, 401),
    () => jsonResponse({ ok: true }),
    () => jsonResponse({ id: 9 }),
  ]);
  await expect(request("/api/posts")).rejects.toMatchObject({ status: 401 });
  await expect(request<{ id: number }>("/api/posts")).resolves.toEqual({ id: 9 });
  expect(calls.filter((call) => call.path === "/api/refresh").length).toBe(2);
});

function imageResponse(bytes = new Uint8Array([1, 2, 3]), status = 200) {
  return new Response(bytes, {
    status,
    headers: { "content-type": "image/png" },
  });
}

describe("受保护附件读取", () => {
  it("按图片协商内容，不把二进制当 JSON 解析", async () => {
    setAuthSession(1);
    const calls = stubFetch([() => imageResponse()]);
    const blob = await requestBlob("/api/feedback/attachments/7");
    expect(blob.size).toBe(3);
    expect(calls[0].accept).toContain("image/");
  });

  it("401 会刷新会话后重放一次，仍失败才报登录失效", async () => {
    setAuthSession(1);
    const calls = stubFetch([
      () => jsonResponse({ message: "未登录" }, 401),
      () => new Response(null, { status: 204 }),
      () => jsonResponse({ message: "未登录" }, 401),
    ]);
    await expect(requestBlob("/api/feedback/attachments/7")).rejects.toMatchObject({
      status: 401,
      code: "attachment_auth_expired",
    });
    expect(calls.map((call) => call.path)).toEqual([
      "/api/feedback/attachments/7",
      "/api/refresh",
      "/api/feedback/attachments/7",
    ]);
  });

  it("404 归类为无权查看，不报成接口数据格式错误", async () => {
    setAuthSession(1);
    stubFetch([() => new Response(null, { status: 404 })]);
    await expect(requestBlob("/api/feedback/attachments/8")).rejects.toMatchObject({
      status: 404,
      code: "attachment_unavailable",
      message: "无权查看该附件，或文件已被删除",
    });
  });

  it("切号会中止在途附件读取", async () => {
    setAuthSession(1);
    let abortSignal: AbortSignal | undefined;
    vi.stubGlobal(
      "fetch",
      (_input: unknown, init: RequestInit = {}) =>
        new Promise<Response>((_resolve, reject) => {
          abortSignal = init.signal ?? undefined;
          init.signal?.addEventListener("abort", () =>
            reject(new DOMException("Aborted", "AbortError")),
          );
        }),
    );
    const pending = requestBlob("/api/feedback/attachments/7");
    await vi.waitFor(() => expect(abortSignal).toBeDefined());
    beginAuthTransition();
    await expect(pending).rejects.toBeInstanceOf(Error);
    expect(abortSignal?.aborted).toBe(true);
  });
});

it.each([
  ["/uploads/ab/hash.jpg", "thumb", "/uploads/ab/hash_v1_thumb.jpg"],
  ["/uploads/ab/hash.jpeg", "medium", "/uploads/ab/hash_v1_medium.jpg"],
  ["/uploads/ab/hash.PNG", "thumb", "/uploads/ab/hash_v1_thumb.png"],
  // GIF 只有静态 PNG 预览，使用 v2 配方。
  ["/uploads/ab/hash.gif", "thumb", "/uploads/ab/hash_v2_thumb.png"],
  // 头像地址带缓存参数，变体文件名不含参数。
  ["/uploads/ab/hash.jpg?v=12", "thumb", "/uploads/ab/hash_v1_thumb.jpg"],
  ["https://sylulive.online/uploads/ab/hash.jpg", "thumb", "/uploads/ab/hash_v1_thumb.jpg"],
  // 已经是变体、不支持的格式和非上传地址都不再推导。
  ["/uploads/ab/hash_v1_thumb.jpg", "medium", undefined],
  ["/uploads/ab/hash.webp", "thumb", undefined],
  ["/api/themes/x/preview/light", "thumb", undefined],
  ["https://example.com/a.jpg", "thumb", undefined],
  [undefined, "thumb", undefined],
] as const)("上传图片 %s 的 %s 变体地址", (value, variant, expected) => {
  vi.stubGlobal("location", { origin: "http://127.0.0.1:5173" });
  try {
    expect(uploadVariantURL(value, variant)).toBe(expected);
  } finally {
    vi.unstubAllGlobals();
  }
});
