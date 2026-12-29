importScripts("./parser.js");
self.onmessage = ({ data }) =>
  self.postMessage(JSON.parse(self.parseCampus(data.text, data.start)));
