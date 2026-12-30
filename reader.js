importScripts("./parser.js");
self.onmessage = ({ data }) => {
  if (data.reportReady) self.postMessage({ready:true});
  self.postMessage(JSON.parse(self.parseCampus(data.text, data.start)));
};
