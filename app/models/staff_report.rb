# スタッフからの報告(匿名可)
#
# 「どんな小さなことでも報告して」と言っても、面と向かって言うのはためらう人がいる。
# その言われなかった小さなことが、あとで大きな事故やトラブルにつながることもある。
# そこで、スタッフが時間割の共有リンクの画面から、ログインなしで責任者に知らせられるようにする。
#
# ■ 受け付けのオン・オフ(Site#staff_reports_enabled。現場ごと・初めはオフ)
# - 切り替えるのは、この現場を使えるログインした人(管理者と現場の責任者)。報告の一覧の画面で切り替える
# - オンのときだけ、共有リンクの画面に「報告する」の入口を出す。オフのときは入口を出さず、
#   送られてきても受け付けない(画面を通さない送信もサーバー側で止める)
# - 報告が多くなりすぎたら止められる。止めても、届いた報告は消えない
#
# ■ 送る(SharedReportsController。共有リンクの画面から)
# - 書式は決めない。本文(body)を自由に書く欄が1つだけ。区分(トラブル・事故など)は選ばせない
#   (どれに当たるか迷って書くのをやめてしまうより、何でも書いてもらうほうを取る)
# - 本文は1000字まで: スマホで2〜3分かけて「いつ・どこで・何があったか」を書いても収まる長さ。
#   これより長いと、責任者が朝の忙しいときに一覧で読み切れない
# - 名前(reporter_name)は任意・30字まで。書かなければ「匿名」として見せる
# - 送れるのは、今使える共有リンク(WorkDay#share_token)からだけ。作り直した古いリンクからは送れない。
#   どの日の時間割のリンクから送られたかを work_date に残す
# - いたずら対策: 同じ現場に、同じ送り元(IP アドレス)からは10分に3件まで。
#   IPv6 は1つの回線に広い範囲のアドレスが割り当てられ、末尾を変えるだけで別の送り元に見えるので、
#   /64(回線1つ分)に丸めて数える。IPv4 はそのまま。同じ Wi-Fi のスタッフはまとめて数えられる
# - 送り元を変えながらの大量送信に備えて、送り元に関係なく、1つの現場に1時間で30件まで
#
# ■ 送り元の IP アドレス(ip_digest)
# - IP アドレスそのものは残さず、アプリの鍵を使ったハッシュ(HMAC-SHA256)にして残す。鍵を知らない人には
#   元のアドレスが分からない。画面にも出さない。使うのは「10分に3件まで」を数えることだけ
# - 30日たったら消す(ForgetStaffReportIpsJob。毎日動く)。報告の本文と名前は、責任者が削除するまで残る
#
# ■ 見る(StaffReportsController)
# - 見られるのは、この現場を使えるログインした人(管理者と現場の責任者)だけ。スタッフどうしには見えない。
#   ほかの現場・ほかの会社の報告は見えない(SiteScoped)
# - 新しい順に、送られた日時・本文・名前(無ければ「匿名」)を出す
# - 「確認した」の印(checked_at・checked_by_email)を付けられ、外せる。未確認の数を時間割の画面に出す
#   (あとで会社と共有するときの「誰がいつ見たか」の手がかりにもなる)
# - 削除できる(確認つき。削除すると戻せない)
# - 届いたことはメールでは知らせない。画面の未確認の数で知る
#
# ■ トラブル報告に上げる(法人プランだけ。TroubleReport の先頭)
# - 一覧の各報告に「トラブル報告に上げる」を出す。押すと、本文が中身に入ったトラブル報告を書く画面が開く。
#   スタッフの名前は入れない。上げた報告には「トラブル報告に上げました」とつなぎを出す
# - この報告を消しても、上げたトラブル報告は残る(つなぎだけが外れる)
class StaffReport < ApplicationRecord
  include SiteScoped

  # 上げたトラブル報告(元を消すと、データベースがつなぎを空にする)
  has_many :trouble_reports, dependent: nil

  BODY_MAX = 1000
  NAME_MAX = 30
  # 同じ現場に、同じ送り元から送れる数
  LIMIT_COUNT = 3
  LIMIT_WITHIN = 10.minutes
  # 送り元に関係なく、1つの現場に送れる数
  SITE_LIMIT_COUNT = 30
  SITE_LIMIT_WITHIN = 1.hour
  # 送り元のハッシュを残す日数
  IP_KEEP = 30.days

  normalizes :body, with: ->(text) { text.gsub("\r\n", "\n").strip }
  normalizes :reporter_name, with: ->(name) { name.squish.presence }

  validates :body, presence: { message: "を書いてください" },
                   length: { maximum: BODY_MAX, message: "は%{count}字までにしてください" }
  validates :reporter_name, length: { maximum: NAME_MAX, message: "は%{count}字までにしてください" }

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }
  scope :unchecked, -> { where(checked_at: nil) }

  # 送り元の IP アドレスを、そのままでは読めない形にする(アプリの鍵を使うので、外からは同じ値を作れない)
  # IPv6 は /64 に丸めてから変える(同じ回線から末尾だけ変えて送られても、同じ送り元として数える)
  def self.digest_ip(ip)
    key = Rails.application.key_generator.generate_key("staff_report_ip_digest", 32)
    OpenSSL::HMAC.hexdigest("SHA256", key, normalize_ip(ip))
  end

  def self.normalize_ip(ip)
    address = IPAddr.new(ip.to_s)
    address.ipv6? ? address.mask(64).to_s : address.to_s
  rescue IPAddr::Error
    ip.to_s
  end

  # この現場に、この送り元から、10分のうちに3件送られているか
  def self.too_many_from?(ip_digest, now: Time.current)
    where(ip_digest:, created_at: (now - LIMIT_WITHIN)..).count >= LIMIT_COUNT
  end

  # この現場に、送り元に関係なく、1時間のうちに30件送られているか
  def self.too_many_for_site?(now: Time.current)
    where(created_at: (now - SITE_LIMIT_WITHIN)..).count >= SITE_LIMIT_COUNT
  end

  # 30日より前の報告から、送り元のハッシュを消す(全会社・全現場。報告そのものは残す)
  def self.forget_old_ips!(now: Time.current)
    unscoped.where(created_at: ...(now - IP_KEEP)).where.not(ip_digest: nil).update_all(ip_digest: nil)
  end

  def display_name = reporter_name.presence || "匿名"
  def checked? = checked_at.present?

  def check!(user)
    update!(checked_at: Time.current, checked_by_email: user.email_address)
  end

  def uncheck!
    update!(checked_at: nil, checked_by_email: nil)
  end
end
