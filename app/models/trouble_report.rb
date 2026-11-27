# トラブル報告(法人プラン・complimentary だけ)
#
# 現場で起きたことを、会社の管理者と現場の責任者が同じページで見て共有する。
# メールで送ると、届くまで・読むまでに時間がかかり、言った・言わないにもなりやすい。
# 会社と現場が同じページを開いておけば、書いたそばから会社にも見え、営業も取引先へのお詫びや
# 提案・フォローに早く動ける。
#
# ■ 使える会社(Organization#trouble_reports?)
# - 法人プラン・complimentary・個人プランのお試し中だけ(Organization#trouble_reports?)。お試しのあとの個人プランは、支払い中・無料のどちらでも使えない
# - 個人プランの人が「記録」の「トラブル報告」のタブを開くと、「法人プランで使えます」と申し込みの案内だけを出す
#   (書く・見る・写真・コメント・確認の印は、URL を直接開いてもサーバー側で止める)
# - 法人から個人に戻った会社の報告は消さない。見せないだけで、また法人になれば見られる
#
# ■ 書く(TroubleReportsController#new・create)
# - 書けるのは、その現場を使えるログインした人(会社の管理者と、その現場の責任者)。書くのは今の現場の分
# - 区分(category): トラブル・事故・傷病者・迷子捜索・その他から1つ。画面では色だけに頼らず文字で見せる
# - 起きた日時(occurred_at): 初めは今。少し前のことも書けるよう変えられる。先の日時は選べない
#   (時計のずれを見込んで、今から10分先までは受け付ける)
# - 場所(location): その現場の配置場所から選ぶか、自由に書く(両方なら「東門 券売機の前」のようにつなぐ)。
#   書かなくてもよい。配置場所の名前を変えたり消したりしても、書いたときの名前のまま残す。
#   自由に書く欄は LOCATION_TEXT_MAX(100字)まで。つないだ全体は LOCATION_MAX(200字)を超えないよう、
#   長すぎる配置場所の名前のほうを切り詰める(配置場所の名前が長くてもエラーにしない)
# - 現場: 書く画面を開いたときの現場(上の帯の「現場」)を隠し欄で送り、その人が使える現場かを確かめて
#   その現場に保存する(書いている間に別のタブで現場を切り替えても、取り違えない)
# - 中身(body): 自由な文章。BODY_MAX(2000字)まで: いつ・どこで・誰が・何があって・どうしたかを
#   スマホで5分ほどかけて書いても収まる長さ。これより長いと、会社の側が読み切れない
# - 写真: 任意・PHOTO_MAX(4枚)まで・1枚10MBまで。保存の前に作り直して位置情報を落とす(TroublePhoto の先頭)
# - 書いた人(user・author_email・author_role): 画面ではメールアドレスと「管理者」「現場の責任者」を出す。
#   ユーザーを消しても、メールと立場は文字で残るので、表示は崩れない
# - スタッフからの報告から上げる(staff_report): スタッフからの報告の一覧の「トラブル報告に上げる」から開くと、
#   報告の文章が中身に入った状態で書く画面が出る。スタッフの名前は入れない(匿名の報告はもちろん、
#   名前つきの報告も。会社の人にまで名前が伝わることを、スタッフは思っていないため)。
#   元の報告とはつなぎを残し、両方の画面から行き来できる。元の報告を消すと、つなぎだけが外れる
#
# ■ 見る(TroubleReportsController#index・show)
# - 会社の管理者は会社の全部の現場の分を、現場の責任者は自分が使える現場の分を、1つのページで書いた順(新しいものが上)に見る
#   (visible_to)。ほかの会社の分は見えない。現場ごとのデータ(SiteScoped)と違い、今の現場では絞らないので、
#   探すときはいつも visible_to を通す
# - コメント(TroubleReportComment): 会社側・現場側のどちらも、短いコメントを書き足せる。返信の入れ子は無し
# - 確認の印(checked_at・checked_by_email): 会社の管理者だけが「確認しました」を押せる(外すこともできる)。
#   誰がいつ確認したかは、現場の責任者にも見せる。「対応中」「対応済み」の札は付けない
# - 削除: 会社の管理者だけ(確認つき。間違えて書いた・写真を取り違えたとき用)。削除すると写真・コメントも消え、戻せない。
#   法人から個人プランに戻った会社でも、管理者は削除だけはできる(個人プランの案内の画面に、区分・起きた日時・
#   現場だけの一覧と「削除」を出す。中身・写真・コメントは見せない)。残しておきたくない情報を消す道を残すため
# - 削除されたトラブル報告を開いていた人の画面は、「このトラブル報告は削除されました」と一覧への道を出す
# - メールでは知らせない。開いている画面に、読み込み直しなしで出す(下)
#
# ■ 開いている画面へのお知らせ(Turbo Streams・Action Cable)
# - 書いた・コメントした・確認の印を付けた/外した・削除したときに、「画面を新しくして」という合図だけを配る
#   (中身は配らない)。受け取った画面は、ログインした本人の権限でページを取り直し、変わったところだけを
#   差し替える(Turbo の morph。スクロールの位置と書きかけのコメントはそのまま)
# - 配り先(stream)は会社と現場で分ける: 会社の分(全部の現場の管理者向け)と、現場ごとの分
#   (stream_for_site)。署名つきの名前でしか受け取れず、受け取る前に TroubleReportsChannel が
#   「この人がこの配り先を見てよいか」を確かめる。ほかの会社の配り先は受け取れない
# - 配り先の名前は「trouble:」で始める。Turbo の既定の受け口(Turbo::StreamsChannel)は、権限を確かめずに
#   署名だけで受け付けるので、「trouble:」で始まる名前は断る(config/initializers/turbo_streams_guard.rb)
#
# ■ 消えるとき
# - 現場を消すと、その現場のトラブル報告・コメント・写真(ファイルも)が一緒に消える。会社を消したときも同じ
class TroubleReport < ApplicationRecord
  BODY_MAX = 2000
  LOCATION_MAX = 200
  LOCATION_TEXT_MAX = 100
  PHOTO_MAX = 4
  # 時計のずれを見込んで、少し先の日時までは受け付ける
  FUTURE_GRACE = 10.minutes

  CATEGORIES = {
    "trouble" => "トラブル",
    "accident" => "事故",
    "injury" => "傷病者",
    "lost_person" => "迷子捜索",
    "other" => "その他"
  }.freeze

  belongs_to :site
  belongs_to :user, optional: true
  belongs_to :staff_report, optional: true
  has_many :comments, -> { order(:created_at, :id) }, class_name: "TroubleReportComment", dependent: :delete_all
  has_many_attached :photos

  # 書く画面で送られた写真(まだ作り直していないもの)。保存の前に TroublePhoto で整えてから添付する
  attr_accessor :photo_uploads
  # 書く画面の場所: 配置場所から選んだ名前と、自由に書いた場所。保存の前に location につなぐ
  attr_accessor :location_post_name, :location_text

  enum :category, CATEGORIES.keys.index_by(&:itself), validate: { message: "を選んでください" }

  normalizes :body, with: ->(text) { text.gsub("\r\n", "\n").strip }
  normalizes :location, with: ->(text) { text.squish.presence }

  validates :body, presence: { message: "を書いてください" },
                   length: { maximum: BODY_MAX, message: "は%{count}字までにしてください" }
  validates :location, length: { maximum: LOCATION_MAX, message: "は%{count}字までにしてください" }
  validates :location_text, length: { maximum: LOCATION_TEXT_MAX, message: "は%{count}字までにしてください" }
  before_validation :join_location, if: -> { !location_post_name.nil? || !location_text.nil? }
  validates :occurred_at, presence: { message: "を入れてください" }
  validate :occurred_at_not_future
  validate :staff_report_in_same_site
  validate :prepare_photos, on: :create

  # 新しく書いた順(少し前のことをあとから書いても、書いたときに一番上に出て見落とされない)
  scope :newest_first, -> { order(created_at: :desc, id: :desc) }
  scope :unchecked, -> { where(checked_at: nil) }
  # この人が見られる報告(会社の管理者は会社の全現場、現場の責任者は担当の現場)
  scope :visible_to, ->(user) { where(site_id: user.accessible_sites.select(:id)) }

  # (after_create_commit などを同じメソッド名で並べると、最後の1つしか効かないので、1つにまとめる)
  after_commit :announce, on: %i[create update destroy], unless: :destroyed_by_association

  # 会社の分の配り先(管理者が見る一覧)と、現場ごとの配り先
  # 名前は「trouble:」で始まる(Turbo の既定の受け口では断る。config/initializers/turbo_streams_guard.rb)
  STREAM_PREFIX = "trouble"
  def self.stream_for_organization(organization) = [ STREAM_PREFIX, organization ]
  def self.stream_for_site(site) = [ STREAM_PREFIX, site ]

  # 開いている画面に「新しくして」の合図を配る(中身は配らない)
  def self.announce_to(site)
    Turbo::StreamsChannel.broadcast_refresh_to(*stream_for_site(site))
    Turbo::StreamsChannel.broadcast_refresh_to(*stream_for_organization(site.organization))
  end

  def category_label = CATEGORIES[category]
  def checked? = checked_at.present?
  def author_role_label = author_role == "admin" ? "管理者" : "現場の責任者"

  def write_author(user)
    self.user = user
    self.author_email = user.email_address
    self.author_role = user.role
  end

  def check!(user)
    update!(checked_at: Time.current, checked_by_email: user.email_address)
  end

  def uncheck!
    update!(checked_at: nil, checked_by_email: nil)
  end

  def announce = self.class.announce_to(site)

  private

  # 「東門 券売機の前」のようにつなぐ。全体が LOCATION_MAX を超えるときは、配置場所の名前のほうを切り詰める
  def join_location
    text = location_text.to_s.squish.presence
    name = location_post_name.to_s.squish.presence
    room = LOCATION_MAX - (text ? text.length + 1 : 0)
    name = name.truncate([ room, 1 ].max, omission: "…") if name
    self.location = [ name, text ].compact.join(" ").presence
  end

  def occurred_at_not_future
    return unless occurred_at && occurred_at > Time.current + FUTURE_GRACE

    errors.add(:occurred_at, "は今より前の日時にしてください")
  end

  def staff_report_in_same_site
    return unless staff_report && staff_report.site_id != site_id

    errors.add(:staff_report, "が見つかりません")
  end

  # 写真の枚数・大きさ・種類を確かめ、位置情報を落とした版を作って添付する(元の写真は残さない)
  def prepare_photos
    uploads = Array(photo_uploads).select { |upload| upload.respond_to?(:path) }
    return if uploads.empty?

    if uploads.size > PHOTO_MAX
      errors.add(:photos, "は#{PHOTO_MAX}枚までにしてください")
    elsif uploads.any? { |upload| upload.size > TroublePhoto::MAX_BYTES }
      errors.add(:photos, "は1枚#{TroublePhoto::MAX_BYTES / 1.megabyte}MBまでにしてください")
    end
    # ほかに直すところがあるときは、写真を作り直す手間をかけない(画面に戻るとき、写真は選び直しになる)
    return if errors.any?

    prepared = uploads.each_with_index.map { |upload, index| TroublePhoto.prepare(upload, index: index + 1) }
    photos.attach(prepared)
  rescue TroublePhoto::Invalid => e
    errors.add(:base, e.message)
  end
end
