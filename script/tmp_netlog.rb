# 一時的: 通信の記録から、漏れの確認の返事と画面の移動の順を出す。取り込む前に消す
require "json"
raw = File.read(ARGV[0]).sub(/,\s*\z/, "")
log = begin JSON.parse(raw) rescue JSON.parse(raw + "]}") end
by = log["events"].group_by { |e| e.dig("source", "id") }
rows = by.filter_map do |_, es|
  url = es.filter_map { |e| p = e["params"]; p["url"] if p.is_a?(Hash) }.first or next
  next unless url =~ %r{passwordsleakcheck|/staffs|/session|/rotation}
  next if url =~ /assets|\.js|\.css/
  status = es.filter_map { |e| p = e["params"]; Array(p["headers"]).first if p.is_a?(Hash) && p["headers"] }.grep(/HTTP|:status/).last
  [ es.first["time"].to_i, es.last["time"].to_i, url[0, 70], status ]
end
rows.sort!
t = rows.first[0]
puts rows.map { |a, b, u, s| "#{a - t}-#{b - t} #{u.sub(%r{https?://[^/]+}) { |h| h.include?("google") ? "LEAK" : "" }} #{s}" }.uniq.first(16).join(" | ")
