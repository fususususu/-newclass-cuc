export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (!url.pathname.startsWith("/v2/") || url.search)
      return new Response(null, { status: 404 });
    return env.BACKEND.fetch(request);
  },
};
