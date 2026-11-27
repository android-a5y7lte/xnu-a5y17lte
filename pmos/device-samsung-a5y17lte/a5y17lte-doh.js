// Galaxy A5 (2017): the home network rewrites plain DNS answers for this phone (google/youtube/facebook
// resolve to unreachable 62.74.133.x addresses, EVIDENCE 116); resolve through DNS over HTTPS instead.
pref("network.trr.mode", 2);
pref("network.trr.uri", "https://1.1.1.1/dns-query");
pref("network.trr.bootstrapAddr", "1.1.1.1");
