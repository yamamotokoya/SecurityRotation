# 紹介ページなどを見た人を「1日に1人」と数えるための、その日だけの覚え書き(DailyPageVisit の先頭)。
#
# - 見分ける手がかりは、IP アドレスとブラウザの種類(UA)を、その日だけの秘密の値(起動後や
#   日付が変わったときに作る乱数)で変換した値(HMAC-SHA256 の先頭16バイト)。元の IP・UA は持たない
# - 置き場所はサーバーのメモリの中だけ。データベース・Solid Cache(本番では cache の SQLite に
#   書かれる)・Cookie には残さない。本番は Puma が1つのプロセスで動くので、メモリで足りる
#   (WEB_CONCURRENCY でプロセスを増やすと、プロセスごとに別々に覚えるので人数が少し多めに出る)
# - 日付が変わったあとの最初の閲覧で、前の日の秘密の値と覚え書きをまとめて捨てる。
#   捨てたあとは、同じ人でも別の人として数える。サーバーを入れ替えた(デプロイした)日も同じ
# - 日付の変わり目に、前の日付の閲覧が遅れて届いたときは、覚え書きを作り直さずに「はじめて」として数える
# - 覚える数は MAX_ENTRIES まで。超えたら、その日はそれ以上覚えずに「はじめて」として数える
class VisitorMemory
  MAX_ENTRIES = 200_000

  @mutex = Mutex.new
  @date = nil
  @secret = nil
  @seen = nil

  class << self
    # その日そのページをはじめて見た人なら true
    def first_visit_today?(page, ip, user_agent, date: Date.current)
      @mutex.synchronize do
        # 新しい日付になったら作り直す。日付の変わり目に届いた古い日付の閲覧は、覚え書きを
        # 前の日に戻さず「はじめて」として数える
        start_day(date) if @date.nil? || date > @date
        return true if date < @date || @seen.size >= MAX_ENTRIES

        !@seen.add?(fingerprint(page, ip, user_agent)).nil?
      end
    end

    # テスト用: 覚え書きを空にする
    def reset!
      @mutex.synchronize { @date = @secret = @seen = nil }
    end

    # テスト用: 今覚えている日付と数(中身は出さない)
    def remembered_date = @date
    def remembered_count = @seen&.size.to_i

    private

    def start_day(date)
      @date = date
      @secret = SecureRandom.bytes(32)
      @seen = Set.new
    end

    def fingerprint(page, ip, user_agent)
      OpenSSL::HMAC.digest("SHA256", @secret, [ page, ip, user_agent ].join("\n")).byteslice(0, 16)
    end
  end
end
