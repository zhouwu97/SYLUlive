import { afterEach, expect, it, vi } from "vitest";
import { beginAuthTransition, setAuthSession } from "./api";
import { mediaLimits, uploadArticleFiles, uploadImageFiles } from "./media";
import { uploadIDs } from "./community";
afterEach(() => { beginAuthTransition(); vi.unstubAllGlobals(); });
it("切号取消批量上传后不会在新会话回退单文件上传", async () => {
  setAuthSession(1);
  let reject!: (error: Error) => void;
  const fetchMock = vi.fn(() => new Promise<Response>((_, fail) => { reject = fail; }));
  vi.stubGlobal("fetch", fetchMock);
  const pending = uploadImageFiles([new File([new Uint8Array([1])], "one.png", { type: "image/png" })]);
  await vi.waitFor(() => expect(fetchMock).toHaveBeenCalledTimes(1));
  setAuthSession(2);
  reject(new DOMException("请求已取消", "AbortError"));
  await expect(pending).rejects.toMatchObject({ name: "AbortError" });
  expect(fetchMock).toHaveBeenCalledTimes(1);
});
it("旧实例缺少批量端点仍可回退，并返回真实文件编号", async () => {
  setAuthSession(1);
  const fetchMock = vi.fn()
    .mockResolvedValueOnce(new Response(JSON.stringify({ message: "接口不存在" }), { status: 404, headers: { "content-type": "application/json" } }))
    .mockResolvedValueOnce(new Response(JSON.stringify({ file_id: 73 }), { status: 200, headers: { "content-type": "application/json" } }));
  vi.stubGlobal("fetch", fetchMock);
  await expect(uploadImageFiles([new File([new Uint8Array([1])], "one.png", { type: "image/png" })])).resolves.toEqual([73]);
  expect(fetchMock.mock.calls.map((args) => args[0])).toEqual(["/api/upload_multiple", "/api/upload"]);
});

it.each([401, 403, 413, 429, 500])("批量上传返回 %s 时保留失败，不额外上传", async (status) => {
  setAuthSession(1);
  const fetchMock = vi.fn().mockImplementation(() => Promise.resolve(new Response(JSON.stringify({ error: "上传被拒绝" }), {
    status, headers: { "content-type": "application/json" },
  })));
  vi.stubGlobal("fetch", fetchMock);
  await expect(uploadImageFiles([new File(["one"], "one.png", { type: "image/png" })])).rejects.toMatchObject({ status });
  expect(fetchMock).toHaveBeenCalledTimes(1);
});

it("批量部分成功时不重复上传，保留服务端错误原因", async () => {
  setAuthSession(1);
  const fetchMock = vi.fn().mockImplementation(() => Promise.resolve(new Response(JSON.stringify({ results: [{ file_id: 73 }, { error: "图片损坏" }] }), {
    status: 200, headers: { "content-type": "application/json" },
  })));
  vi.stubGlobal("fetch", fetchMock);
  await expect(uploadImageFiles(["one", "two"].map((name) => new File([name], `${name}.png`, { type: "image/png" })))).rejects.toThrow("图片损坏");
  expect(fetchMock).toHaveBeenCalledTimes(1);
});

it("相同文件的上传缓存只在原会话内复用，A → B → A 重新上传", async () => {
  setAuthSession(1);
  let id = 70;
  const fetchMock = vi.fn().mockImplementation(() => Promise.resolve(new Response(JSON.stringify({ results: [{ file_id: ++id }] }), {
    headers: { "content-type": "application/json" },
  })));
  vi.stubGlobal("fetch", fetchMock);
  const form = new FormData();
  form.append("images", new File(["one"], "one.png", { type: "image/png" }));
  await expect(uploadIDs(form)).resolves.toEqual([71]);
  await expect(uploadIDs(form)).resolves.toEqual([71]);
  setAuthSession(2);
  await expect(uploadIDs(form)).resolves.toEqual([72]);
  setAuthSession(1);
  await expect(uploadIDs(form)).resolves.toEqual([73]);
  expect(fetchMock).toHaveBeenCalledTimes(3);
});

it('批量部分失败后重试仅上传失败项目，保留成功编号和图片顺序', async () => {
  setAuthSession(1);
  const fetchMock = vi.fn()
    .mockResolvedValueOnce(new Response(JSON.stringify({results: [{file_id: 71}, {error: '第二张读取失败'}]}), {headers: {'content-type': 'application/json'}}))
    .mockResolvedValueOnce(new Response(JSON.stringify({results: [{file_id: 72}]}), {headers: {'content-type': 'application/json'}}));
  vi.stubGlobal('fetch', fetchMock);
  const form = new FormData();
  form.append('images', new File(['one'], 'one.png', {type: 'image/png'}));
  form.append('images', new File(['two'], 'two.png', {type: 'image/png'}));
  await expect(uploadIDs(form)).rejects.toThrow('第二张读取失败');
  await expect(uploadIDs(form)).resolves.toEqual([71, 72]);
  const retried = fetchMock.mock.calls[1][1].body as FormData;
  expect(retried.getAll('files').map(file => (file as File).name)).toEqual(['two.png']);
});

it('主动取消批量上传不回退旧接口，也不能写入上传缓存', async () => {
  setAuthSession(1);
  const controller = new AbortController();
  let resolve!: (response: Response) => void;
  const fetchMock = vi.fn(() => new Promise<Response>(done => {resolve = done;}));
  vi.stubGlobal('fetch', fetchMock);
  const form = new FormData(); form.append('images', new File(['one'], 'one.png', {type: 'image/png'}));
  const pending = uploadIDs(form, undefined, {signal: controller.signal});
  await vi.waitFor(() => expect(fetchMock).toHaveBeenCalledTimes(1));
  controller.abort(); resolve(new Response('{}', {status: 404, headers: {'content-type': 'application/json'}}));
  await expect(pending).rejects.toMatchObject({name: 'AbortError'});
  expect(fetchMock).toHaveBeenCalledTimes(1);
});

it('文章模式分批上传 20 张图片，保持全局 9 图限制且批次失败后重试不重传已成功图片', async () => {
  expect(mediaLimits.maxCount).toBe(9);
  setAuthSession(1);
  let nextId = 1000;
  let callCount = 0;
  const fetchMock = vi.fn((_url: string, init?: RequestInit) => {
    callCount++;
    const batch = (init?.body as FormData).getAll('files') as File[];
    // 第一次调用上传第 2 批时模拟失败，验证第 1 批的 9 个编号已缓存不重传。
    if (callCount === 2) {
      return Promise.resolve(new Response(JSON.stringify({error: '网络抖动'}), {
        status: 500, headers: {'content-type': 'application/json'},
      }));
    }
    return Promise.resolve(new Response(JSON.stringify({
      results: batch.map(() => ({file_id: ++nextId})),
    }), {headers: {'content-type': 'application/json'}}));
  });
  vi.stubGlobal('fetch', fetchMock);

  const files = Array.from({length: 20}, (_, i) => new File([`img-${i}`], `img-${i}.png`, {type: 'image/png'}));
  await expect(uploadArticleFiles(files)).rejects.toThrow('网络抖动');
  // 第 1 批（9 张）成功 + 第 2 批（9 张）失败
  expect(fetchMock).toHaveBeenCalledTimes(2);
  expect(((fetchMock.mock.calls[0][1] as RequestInit).body as FormData).getAll('files')).toHaveLength(9);

  // 重试只传剩余 11 张（分 9 + 2 两批），并完整返回全部 20 张的 file_id 映射。
  const uploaded = await uploadArticleFiles(files);
  expect(uploaded.size).toBe(20);
  expect(fetchMock).toHaveBeenCalledTimes(4);
  expect(((fetchMock.mock.calls[2][1] as RequestInit).body as FormData).getAll('files')).toHaveLength(9);
  expect(((fetchMock.mock.calls[3][1] as RequestInit).body as FormData).getAll('files')).toHaveLength(2);

  // 超过 20 张被拒绝。
  const tooMany = [...files, new File(['extra'], 'extra.png', {type: 'image/png'})];
  await expect(uploadArticleFiles(tooMany)).rejects.toThrow(/20/);
});
