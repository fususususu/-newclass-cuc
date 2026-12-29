export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (
      !["/latest", "/restore", "/publish", "/pair"].includes(url.pathname) ||
      url.search
    )
      return new Response(null, { status: 404 });
    return env.BACKEND.fetch(request);
  },
};
