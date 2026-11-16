# 個人プランで上限に当たったとき(または上限で使えない機能を開いたとき)に出す、プランの案内。
# 「何が止まったか」はその場の文(フラッシュの文字や画面の文)で伝え、ここでは
# 「個人プランで支払えば何ができるか → 法人プランなら上限なし → 会社に相談するときの資料・申し込み」を出す。
#
# 場面(KINDS):
# - attendance: 1日・1現場の出勤人数の上限(AttendanceLimit。出勤にする・取り込み・自動配置・時間割の作成)
# - site: 2つ目の現場(会社の設定) / user: ログインできる人の追加(会社の設定)
# - csv: 記録の CSV の書き出し / records: 記録を見られる期間の外 / trouble: トラブル報告
#
# 出すのは個人プランの会社だけ(試用中・無料・支払い中)。法人・complimentary には出さない(for が nil)。
# 「個人プランで支払えば」は、無料プランのときだけ(人数と記録の期間。現場・ログイン・CSV・トラブル報告は
# 支払っても変わらないので言わない)。金額・人数はすべて Organization の定数から出す。
#
# フラッシュで出すとき: コントローラは flash[:plan_guide] に場面の名前(KINDS のどれか)だけを入れ、
# 画面(layouts/application)が shared/_plan_guide の部品で文とリンクを組む。文やリンクの HTML を
# フラッシュに入れない(html_safe を使わない)ので、利用者の入力が HTML として出ることはない。
#
# 出した回数(人数は数えない。会社・人の情報も残さない。数字の画面の Funnel#limit_rows):
# - 実際に止められて、フラッシュの下に案内を出したとき: DailyPageVisit の page「limit/<場面>」
# - 画面を開いただけで出る案内(会社の設定・記録・トラブル報告の画面の中): page「limit_view/<場面>」で別に数える
#
# 1画面に出すのは、ボタン(お支払い・法人の申し込み・資料)の組を1つだけ(PlanGuideHelper):
# - フラッシュの案内を出したときは、同じ場面の画面の中の案内を出さず、ほかの場面の画面の中の案内は文だけにする
# - フラッシュが無いときは、画面の上のほうの案内だけにボタンを付け、あとの案内は文だけにする
class PlanGuide
  KINDS = %w[attendance site user csv records trouble].freeze
  LABELS = {
    "attendance" => "1日の出勤人数の上限", "site" => "2つ目の現場", "user" => "ログインできる人の追加",
    "csv" => "CSV の書き出し", "records" => "記録を見られる期間", "trouble" => "トラブル報告"
  }.freeze

  attr_reader :kind, :organization

  def self.visit_page(kind, view: false) = "#{view ? 'limit_view' : 'limit'}/#{kind}"
  def self.visit_pages = KINDS.flat_map { |kind| [ visit_page(kind), visit_page(kind, view: true) ] }

  # 出さない場面・会社なら nil
  def self.for(kind, organization)
    kind = kind.to_s
    return nil unless KINDS.include?(kind) && organization&.personal?

    new(kind, organization)
  end

  def initialize(kind, organization)
    @kind = kind
    @organization = organization
  end

  # 個人プランで支払えばできること(無料プランで、支払うと変わる場面だけ。無ければ nil)
  def personal_text
    return nil unless organization.free_tier?

    case kind
    when "attendance"
      "月#{yen(Organization::MONTHLY_PRICE_YEN)}円の個人プランなら、1日#{Organization::PERSONAL_ATTENDANCE_LIMIT}人まで出勤にできます。"
    when "records"
      "月#{yen(Organization::MONTHLY_PRICE_YEN)}円の個人プランなら、直近#{Organization::RECORD_VIEW_DAYS_PERSONAL}日分を見られます。"
    end
  end

  # 法人プランならできること
  def corporate_text
    case kind
    when "attendance"
      if organization.personal_paid?
        "法人プラン（1事業所ごとに月#{yen(Organization::CORPORATE_MONTHLY_PRICE_YEN)}円）なら、出勤の人数に上限はありません。"
      else
        "法人プランなら、出勤の人数に上限はありません。"
      end
    when "site" then "法人プランなら、現場の数に上限はなく、会社の名簿1つで複数の現場を回せます。"
    when "user" then "法人プランなら、事務所の人や現場の責任者も、それぞれのアカウントでログインできます（人数の上限なし）。"
    when "csv" then "法人プランなら、期間を選んで、時間割の記録と出勤の一覧を CSV（Excel で開ける形）で書き出せます。"
    when "records" then "法人プランなら、期間の制限なく見られます。"
    when "trouble" then "法人プランなら、現場で起きたことを、会社の管理者と現場の責任者が同じページで見て共有できます。"
    end
  end

  # お支払いの画面へのボタンを出すか(個人プランで支払えば変わる場面だけ)
  def billing_link? = personal_text.present?

  # 回数を数える(失敗しても画面は出す)。view: true は画面を開いただけで出した案内
  def count!(view: false, date: Date.current)
    DailyPageVisit.upsert({ date:, page: self.class.visit_page(kind, view:), source: DailyPageVisit::INTERNAL, utm_source: "", visitors: 0, views: 1 },
                          unique_by: :index_daily_page_visits_unique, on_duplicate: Arel.sql("views = views + 1"))
  rescue StandardError => e
    Rails.error.report(e, handled: true, context: { plan_guide: kind })
    nil
  end

  private

  def yen(amount) = amount.to_fs(:delimited)
end
