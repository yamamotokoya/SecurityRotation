# 運営者の数字の画面(FunnelsController)で出す、入口から支払いまでの数。期間(日付の範囲)ごとに数える。
#
# 運営者が「テスト」の印を付けた会社・法人の申し込み(test_marked。Organization の not_test)は、どの数にも入れない。
#
# 紹介ページ(LP)は2つある: / (page「landing」)と、イベント会社向けの /event (page「event」。2026-12-03)。
# どちらからも同じ申し込みの画面へ進むので、「LP を見た人」・日ごと・来た元・utm_source は2つを合わせて数え、
# ページ別の人数(landing_page_rows)と、公式アカウントからの人数(sns_rows)では分けて出す
#
# 個人の流れ:
# 1. LP を見た人: DailyPageVisit の landing・event の人数(日ごとに数えた延べ人数)。サイト内から開いた分は入れない
# 2. 申し込みの画面を開いた人: DailyPageVisit の signup の人数
# 3. 申し込み: 期間に /signup から作られた会社の数(見本から切り替えた会社は、申し込みの画面を通らないので
#    ここには入れず、見本の段で別に数える。申し込みの画面 → 申し込みの割合が高く見えないように)。/signup で作った会社だけが試用の終わる日
#    (trial_ends_at)を持つので、それで見分ける(rake で作った会社・サンプルは入らない)。
#    今は法人に切り替わった会社も、申し込んだときは個人なので入れる
# 4. 現場を登録した: 3 の会社のうち、現場が1つでもある会社。2026-11-28 から、申し込みのあと
#    「現場の登録」(現場名と始業・終業。SiteSetupsController)で現場を作るので、そこで止まった人が分かる
#    (それより前の申し込みは、申し込みと一緒に現場ができたので、みな数える)
# 5. 使い始めた: 3 の会社のうち、試用の終わる日までに時間割を1回でも作った会社(会社を作った日時より前に
#    作られたものは数えない。見本から切り替えた会社の、見本が入れておいた過去の時間割を数えないため)。
#    時間割の作成・一括作成の変更の記録(ScheduleChangeLog)か、時間割のコマ(ScheduleSlot)・
#    時間割の記録(ScheduleRecord)が試用中に作られていれば数える(消したコマは記録から拾う)
# 6. 支払い: 3 の会社のうち、カードの支払いを登録した会社(Stripe の定期支払いがある)。
#    あとで解約しても数える。支払いの途中で止まったもの(incomplete・incomplete_expired)は入れない
#    (状態がまだ写っていない=NULL の会社は入れる)
# 3〜6 は「期間に申し込んだ会社が、今どうなっているか」なので、最近の期間は、試用が終わって
# いない会社が多く、支払いの数はあとから増える
#
# 法人の流れ:
# 1. LP を見た人 → 2. 法人の申し込みの画面(/apply)を開いた人 → 3. 法人の申し込み
#    (期間に届いた CorporateApplication の数)
#
# 共有リンクからの流れ(share_steps):
# スタッフ向けの共有リンクの画面の下の1行(utm_source=share)から来た人の、LP を見た → 申し込みの画面を
# 開いた・法人の申し込みの画面を開いた。LP のボタンが utm_source を引き継ぐので分けて数えられる。
# 申し込み(会社)そのものには来た元を残していない(データベースに持たない)ので、申し込み以降は分けない
#
# 登録なしで触れる見本(demo_steps。DemoSite の先頭):
# 1. 見本を始めた: DailyPageVisit の page「demo」(1回始めるごとに1人)
# 2. 見本で時間割を作った: page「demo_schedule」(見本ごとに、初めて時間割を作ったときに1人)
# 3. 切り替えの画面を開いた: page「demo_switch_page」(帯・手順の「この続きから使う」。見本ごとに1回。DemoSwitch の先頭)
# 4. 見本の続きから試用を始めた: 期間に申し込んだ会社(個人の流れの 3)のうち、signup_source が DemoSwitch::SOURCE の会社。
#    切り替えた会社は、個人の流れの 3〜6 には入れない。そのうち試用中に時間割を作った・支払いを登録した数は見本の欄に別に出す
#    (切り替えた日時を作った日時〔created_at〕にするので、期間・試用のアンケート・動画ごとの申し込みの数には入る)
# 別に、見本を終えてから申し込んだ数(demo_restart_signups): 切り替えの画面の「見本を使わずに申し込む」・
# 見本から来た印の付いた申し込みの画面から申し込んだ会社(signup_source が demo)。その場で申し込んだ人だけ
# (cookie で覚えないので、あとで戻って申し込んだ人は入らない)。その申し込みの画面を開いた数(page「signup」の
# utm_source=demo)も出す
# 見本のままの会社は trial_ends_at を持たないので、個人の流れの申し込みには入らない。
# 混み合いで断った回数(demo_busy_count)は page「demo_busy」の回数
#
# 現場の手引き(guide_rows): 一覧と記事ごとの、見た人(人数)・開かれた回数・そのうち検索サイトから来た人。
# 記事は DailyPageVisit の page「guide/<slug>」、一覧は「guide」(GuideArticle の先頭)
#
# 無料のひな形のダウンロード(template_rows): ひな形ごとの、ダウンロードした人(人数)・回数・そのうちサイト内
# (記事・一覧)から押した人。DailyPageVisit の page「template/<slug>」(FreeTemplate の先頭)
#
# 「会社に頼む」ための1枚(for_company_visitors): /for-company を見た人。LP からの一本道ではない
# (支払いの画面・上限の案内からリンクを送られて開く)ので、段階には入れず、人数だけ出す。
# ログインしている人(頼む側の現場の責任者)は数えないので、主に渡された上司・事務所の人の数になる
#
# 上限の案内(limit_rows): 個人プランの案内(PlanGuide)を出した回数を、場面ごとに。ログインしている人の
# 画面なので、人数は数えず回数だけ。実際に止められたとき(page「limit/<場面>」)と、画面を開いただけで
# 出したとき(page「limit_view/<場面>」)を分ける
#
# 公式アカウントから(sns_rows): utm_source が x・threads・instagram・youtube・tiktok の人数を、紹介ページ(/)・
# イベント向けの紹介ページ(/event)・現場の手引きで分けて出す
#
# 動画ごと(content_rows。2026-12-04): リンクに付けた動画ごとの印(utm_content。DailyPageVisit の先頭)ごとに、
# - 紹介ページ(/ と /event。サイト内から開いた分は入れない)を見た人数と、その utm_source ごとの内訳
# - そこから申し込んだ数: 期間に申し込んだ会社(個人の流れの 3)・期間に届いた法人の申し込みのうち、
#   はじめて来たときの印(first_touch_content。FirstTouch の先頭)がその印のもの。
#   前に印なしで来たことがある人は Cookie を上書きしないので、ここには入らない(少なめに出る)
# 印は SNS をまたいで同じ番号を使う決まり(marketing/video/posting-instructions.md)なので、SNS は合わせて1行にする
#
# 試用のアンケートと延長(trial_survey): 期間に申し込んだ会社(個人の流れの 3)のうち、
# - アンケートを出し始める日(Organization::SURVEY_FROM_DAY 日目)に届いた会社 → そのうち答えた会社 → 延ばした会社
# - 答えた会社・答えなかった会社(どちらも 10日目に届いた会社)の、支払いを登録した数(延長が効いているかを見る)
# - 延ばした会社のうち、支払いを登録した・今は法人の会社
# 試用のあとに選ぶ画面(plan_choice): 同じ会社のうち、選ぶ画面を出した・法人/個人/無料を選んだ(個人を選んで
# 実際に支払いを登録した)・選ばなかった
#
# 使っている人の声(feedbacks): 期間に届いたアンケート(Feedback)を新しい順に FEEDBACK_LIMIT 件まで。
# 答えの内訳(answer_counts)は期間に届いた全部で数える。前の一言の欄の行(選ぶ答えが空)は内訳に入れない。
# 会社をまたいで見るので unscoped で読む(運営者だけの画面。お客さまの画面には出さない)
#
# 割合(rate)は、1つ前の段階の数に対する割合。1つ前が0なら出さない
class Funnel
  Step = Struct.new(:key, :label, :count, :rate, :note, keyword_init: true)
  GuideRow = Struct.new(:label, :path, :visitors, :views, :search_visitors, keyword_init: true)
  TemplateRow = Struct.new(:label, :path, :visitors, :views, :internal_visitors, keyword_init: true)
  SnsRow = Struct.new(:label, :landing, :event, :guide, keyword_init: true)
  LandingPageRow = Struct.new(:label, :path, :visitors, :views, keyword_init: true)
  ContentRow = Struct.new(:content, :visitors, :by_source, :signups, :applications, keyword_init: true)
  CONTENT_ROWS_LIMIT = 30
  # ページ別の表の名前と道(DailyPageVisit::LANDING_PAGES の順)
  LANDING_PAGE_LABELS = { "landing" => [ "紹介ページ", "/" ], "event" => [ "イベント向けの紹介ページ", "/event" ] }.freeze

  # 「検索から」と数える来た元(DailyPageVisit::KNOWN_SOURCES の名前)
  SEARCH_SOURCES = %w[google yahoo bing.com duckduckgo.com].freeze

  UNPAID_STATUSES = %w[incomplete incomplete_expired].freeze
  SCHEDULE_CREATED_SUMMARY = "%時間割の%作成"

  FEEDBACK_LIMIT = 200
  DEMO_UTM_SOURCE = "demo"

  attr_reader :range

  def initialize(range)
    @range = range
  end

  def personal_steps
    @personal_steps ||= build_steps(
      [ :landing, "紹介ページ（LP）を見た", landing_visitors ],
      [ :signup_page, "申し込みの画面を開いた", page_visitors("signup") ],
      [ :signups, "申し込んだ（試用を始めた）", form_signup_organizations.size ],
      [ :site_registered, "現場を登録した", Organization.where(id: form_signup_organizations).joins(:sites).distinct.count ],
      [ :started, "使い始めた（試用中に時間割を作った）", started_organization_ids.size ],
      [ :paid, "支払いを登録した", paid_count_among(form_signup_organizations) ]
    )
  end

  def corporate_steps
    @corporate_steps ||= build_steps(
      [ :landing, "紹介ページ（LP）を見た", landing_visitors ],
      [ :apply_page, "法人の申し込みの画面を開いた", page_visitors("apply") ],
      [ :applications, "法人の申し込みが届いた", corporate_applications ]
    )
  end

  def demo_steps
    @demo_steps ||= build_steps(
      [ :demo, "見本を始めた", visits("demo").sum(:visitors) ],
      [ :demo_schedule, "見本で時間割を作った", visits("demo_schedule").sum(:visitors) ],
      [ :demo_switch_page, "「この続きから使う」の画面を開いた", visits("demo_switch_page").sum(:visitors) ],
      [ :demo_switches, "見本の続きから試用を始めた", switched_organizations.size ]
    )
  end

  # 見本の続きから試用を始めた会社のうち、試用中に時間割を作った・支払いを登録した数(個人の流れと同じ数え方)
  def demo_switch_started = switched_organizations.empty? ? 0 : started_ids_among(switched_organizations).size
  def demo_switch_paid = paid_count_among(switched_organizations)

  # 見本を終えてから申し込みの画面を開いた人数・申し込んだ会社の数(先頭の決まり)
  def demo_restart_signup_page_visitors = visits("signup").where(utm_source: DEMO_UTM_SOURCE).sum(:visitors)
  def demo_restart_signups = Organization.where(id: signup_organizations, signup_source: DEMO_UTM_SOURCE).count

  def demo_busy_count = visits("demo_busy").sum(:views)

  # 共有リンク(utm_source=share)から来た人の流れ。申し込みの画面と法人の申し込みの画面は、
  # どちらも LP を見た人に対する割合(rate)を持つ(LP から2つに分かれるので、1つ前は LP)
  def share_steps
    @share_steps ||= begin
      share = DailyPageVisit::SHARE_UTM_SOURCE
      landing = landing_visits.where(utm_source: share).sum(:visitors)
      rate = ->(count) { landing.positive? ? (count * 100.0 / landing).round : nil }
      signup = visits("signup").where(utm_source: share).sum(:visitors)
      apply = visits("apply").where(utm_source: share).sum(:visitors)
      [ Step.new(key: :landing, label: "紹介ページ（LP）を見た", count: landing),
        Step.new(key: :signup_page, label: "申し込みの画面を開いた", count: signup, rate: rate.(signup)),
        Step.new(key: :apply_page, label: "法人の申し込みの画面を開いた", count: apply, rate: rate.(apply)) ]
    end
  end

  # LP の人数・回数は、サイト内から開いた分を入れない(DailyPageVisit の先頭。数え方を変える前に
  # 人数に入っていた分も、ここで外す)
  def landing_visitors = landing_visits.sum(:visitors)
  def landing_views = landing_visits.sum(:views)
  # サイト内から LP を開いた回数(人数・回数とは別に、参考に出す)
  def landing_internal_views = visits(DailyPageVisit::LANDING_PAGES).where(source: DailyPageVisit::INTERNAL).sum(:views)

  # 紹介ページ別(/ と /event)の人数・回数(サイト内から開いた分は入れない)
  def landing_page_rows
    visitors = landing_visits.group(:page).sum(:visitors)
    views = landing_visits.group(:page).sum(:views)
    DailyPageVisit::LANDING_PAGES.map do |page|
      label, path = LANDING_PAGE_LABELS.fetch(page)
      LandingPageRow.new(label:, path:, visitors: visitors[page].to_i, views: views[page].to_i)
    end
  end

  # 日ごとの LP の人数。期間のすべての日を、0の日も入れて返す
  def daily_landing
    counts = landing_visits.group(:date).sum(:visitors)
    range.map { |date| [ date, counts[date].to_i ] }
  end

  # LP の来た元(ホスト名)の上位(サイト内は入れない)。共有リンク(utm_source=share)から来た分は、
  # Referer が無く「直接」になるので、来た元にかかわらず「共有リンクから」(share)にまとめて分ける
  def top_sources(limit = 10)
    source = Arel.sql(DailyPageVisit.sanitize_sql_array(
      [ "CASE WHEN utm_source = ? THEN ? ELSE source END", DailyPageVisit::SHARE_UTM_SOURCE, DailyPageVisit::SHARE_UTM_SOURCE ]))
    landing_visits.group(source).order(Arel.sql("SUM(visitors) DESC, SUM(views) DESC"))
                     .limit(limit).pluck(source, Arel.sql("SUM(visitors)"), Arel.sql("SUM(views)"))
  end

  # LP の utm_source の上位(utm_source の無い閲覧・サイト内は入れない)
  def top_utm_sources(limit = 10)
    landing_visits.where.not(utm_source: "").group(:utm_source)
                     .order(Arel.sql("SUM(visitors) DESC, SUM(views) DESC"))
                     .limit(limit).pluck(:utm_source, Arel.sql("SUM(visitors)"), Arel.sql("SUM(views)"))
  end

  # 現場の手引きの一覧と記事ごとの数(記事は新しい順。GuideArticle.all の並び)
  def guide_rows
    @guide_rows ||= begin
      pages = GuideArticle.visit_pages
      scope = DailyPageVisit.between(range).where(page: pages)
      visitors = scope.group(:page).sum(:visitors)
      views = scope.group(:page).sum(:views)
      searched = scope.where(source: SEARCH_SOURCES).group(:page).sum(:visitors)
      row = ->(label, path, page) {
        GuideRow.new(label:, path:, visitors: visitors[page].to_i, views: views[page].to_i, search_visitors: searched[page].to_i)
      }
      [ row.("記事の一覧", "/guide", GuideArticle::INDEX_VISIT_PAGE),
        *GuideArticle.all.map { |article| row.(article.title, article.path, article.visit_page) } ]
    end
  end

  # 無料のひな形ごとのダウンロードの数(FreeTemplate.all の並び)
  def template_rows
    @template_rows ||= begin
      scope = DailyPageVisit.between(range).where(page: FreeTemplate.visit_pages)
      visitors = scope.group(:page).sum(:visitors)
      views = scope.group(:page).sum(:views)
      internal = scope.where(source: DailyPageVisit::INTERNAL).group(:page).sum(:visitors)
      FreeTemplate.all.map do |template|
        page = template.visit_page
        TemplateRow.new(label: template.label, path: template.path, visitors: visitors[page].to_i,
                        views: views[page].to_i, internal_visitors: internal[page].to_i)
      end
    end
  end

  # 公式アカウント(utm_source が x・threads・instagram など)から来た人。紹介ページはサイト内から開いた分を入れない
  def sns_rows
    by_page = landing_visits.where(utm_source: DailyPageVisit::SNS_UTM_SOURCES.keys).group(:page, :utm_source).sum(:visitors)
    guide = DailyPageVisit.between(range).where(page: GuideArticle.visit_pages, utm_source: DailyPageVisit::SNS_UTM_SOURCES.keys)
                          .group(:utm_source).sum(:visitors)
    DailyPageVisit::SNS_UTM_SOURCES.map do |utm, label|
      SnsRow.new(label:, landing: by_page[[ "landing", utm ]].to_i, event: by_page[[ "event", utm ]].to_i, guide: guide[utm].to_i)
    end
  end

  # 動画ごと(utm_content)の人数と申し込み(先頭の決まり)。人数の多い順
  def content_rows
    @content_rows ||= begin
      visits = landing_visits.where.not(utm_content: "")
      visitors = visits.group(:utm_content).sum(:visitors)
      by_source = visits.group(:utm_content, :utm_source).sum(:visitors)
      signups = Organization.where(id: signup_organizations).where.not(first_touch_content: [ nil, "" ])
                            .group(:first_touch_content).count
      applications = CorporateApplication.not_test.where(created_at: time_range).where.not(first_touch_content: [ nil, "" ])
                                         .group(:first_touch_content).count
      contents = (visitors.keys + signups.keys + applications.keys).uniq
      rows = contents.map do |content|
        sources = by_source.select { |(c, _utm), count| c == content && count.positive? }
                           .map { |(_c, utm), count| [ utm, count ] }.sort_by { |utm, count| [ -count, utm ] }
        ContentRow.new(content:, visitors: visitors[content].to_i, by_source: sources,
                       signups: signups[content].to_i, applications: applications[content].to_i)
      end
      rows.sort_by { |row| [ -row.visitors, -(row.signups + row.applications), row.content ] }.first(CONTENT_ROWS_LIMIT)
    end
  end

  LimitRow = Struct.new(:label, :stopped, :shown, keyword_init: true)

  # 上限の案内を出した回数(場面ごと。PlanGuide::KINDS の順)。stopped は止められたとき、shown は画面を開いただけ
  def limit_rows
    views = DailyPageVisit.between(range).where(page: PlanGuide.visit_pages).group(:page).sum(:views)
    PlanGuide::KINDS.map do |kind|
      LimitRow.new(label: PlanGuide::LABELS.fetch(kind), stopped: views[PlanGuide.visit_page(kind)].to_i,
                   shown: views[PlanGuide.visit_page(kind, view: true)].to_i)
    end
  end

  def for_company_visitors = visits("for_company").sum(:visitors)
  def for_company_views = visits("for_company").sum(:views)

  # 運営者の申し込みの一覧(OperatorSignupsController)で、会社ごとの進み具合を出す。
  # 数字と同じ数え方で、テストの印の付いた会社も含めて見る
  def self.progress_for(organizations)
    ids = organizations.map(&:id)
    funnel = new(Date.current..Date.current)
    started = ids.empty? ? Set.new : funnel.started_ids_among(ids).to_set
    with_site = Site.where(organization_id: ids).distinct.pluck(:organization_id).to_set
    answered = Feedback.unscoped.where(organization_id: ids).distinct.pluck(:organization_id).to_set
    organizations.to_h do |organization|
      [ organization.id, { site: with_site.include?(organization.id), started: started.include?(organization.id),
                           paid: funnel.paid_registered?(organization), answered: answered.include?(organization.id) } ]
    end
  end

  # 今の契約(期間に関係なく、今の時点)。お試し中でも支払いを登録した会社は「支払い登録済み」に入れ、
  # 「お試し中(支払い未登録)」とは重ねない
  def current_paid_personal = Organization.not_test.personal.where(subscription_status: Organization::PAID_STATUSES).count
  def current_corporate = Organization.not_test.corporate.count

  def current_in_trial = current_in_trial_scope.count

  # お試し中(支払い未登録)のうち、アンケートに答えて延ばした会社
  def current_in_extended_trial = current_in_trial_scope.where.not(trial_extended_at: nil).count

  # 試用のアンケートと延長(先頭の決まり)
  def trial_survey
    @trial_survey ||= begin
      organizations = Organization.where(id: signup_organizations).to_a
      reached = organizations.select { |organization| (organization.signup_day_number || 0) >= Organization::SURVEY_FROM_DAY }
      answered_ids = Feedback.unscoped.where(organization_id: organizations.map(&:id)).distinct.pluck(:organization_id).to_set
      answered, not_answered = reached.partition { |organization| answered_ids.include?(organization.id) }
      extended = organizations.select(&:trial_extended?)
      {
        reached: reached.size, answered: answered.size, extended: extended.size,
        answered_paid: answered.count { |organization| paid_registered?(organization) },
        not_answered: not_answered.size,
        not_answered_paid: not_answered.count { |organization| paid_registered?(organization) },
        extended_paid: extended.count { |organization| paid_registered?(organization) },
        extended_corporate: extended.count(&:corporate?)
      }
    end
  end

  # 試用のあとに選ぶ画面(先頭の決まり)
  def plan_choice
    @plan_choice ||= begin
      organizations = Organization.where(id: signup_organizations).where.not(plan_choice_shown_at: nil).to_a
      chosen = organizations.select(&:plan_chosen_at)
      counts = chosen.group_by(&:plan_choice).transform_values(&:size)
      {
        shown: organizations.size, corporate: counts["corporate"].to_i, personal: counts["personal"].to_i,
        personal_paid: chosen.count { |organization| organization.plan_choice == "personal" && paid_registered?(organization) },
        free: counts["free"].to_i, not_chosen: organizations.size - chosen.size
      }
    end
  end

  # アンケートの答えの内訳(期間に届いた分)。{ 質問 => { 答え => 件数 } }
  def answer_counts
    @answer_counts ||= Feedback::QUESTIONS.keys.to_h do |key|
      [ key, real_feedbacks.where.not(key => nil).group(key).count ]
    end
  end

  # 使っている人の声(期間に届いた一言。会社をまたいで見るので unscoped)
  def feedbacks
    @feedbacks ||= real_feedbacks.includes(:organization)
      .order(created_at: :desc, id: :desc).limit(FEEDBACK_LIMIT).to_a
  end

  def feedback_count
    @feedback_count ||= real_feedbacks.count
  end

  private

  # 期間に届いたアンケート(テストの印の付いた会社の分は外す。会社をまたいで見るので unscoped)
  def real_feedbacks = Feedback.unscoped.where(created_at: time_range, organization_id: Organization.not_test.select(:id))

  def current_in_trial_scope
    Organization.not_test.personal.where(trial_ends_at: Time.current..)
                .where("subscription_status IS NULL OR subscription_status NOT IN (?)", Organization::PAID_STATUSES)
  end

  # 支払いを登録した(個人の流れの 5 と同じ数え方)
  def paid_registered?(organization)
    organization.stripe_subscription_id.present? && !UNPAID_STATUSES.include?(organization.subscription_status)
  end

  def time_range = range.first.in_time_zone.beginning_of_day..range.last.in_time_zone.end_of_day

  def visits(page) = DailyPageVisit.between(range).where(page:)
  def landing_visits = visits(DailyPageVisit::LANDING_PAGES).where.not(source: DailyPageVisit::INTERNAL)
  def page_visitors(page) = visits(page).sum(:visitors)

  def signup_organizations
    @signup_organizations ||= Organization.not_test.where(created_at: time_range).where.not(trial_ends_at: nil).pluck(:id)
  end

  # 見本から切り替えた会社(signup_source が DemoSwitch::SOURCE)。見本の段で別に数える
  def switched_organizations
    @switched_organizations ||= Organization.where(id: signup_organizations, signup_source: DemoSwitch::SOURCE).pluck(:id)
  end

  # 申し込みの画面(/signup)から申し込んだ会社(個人の流れの 3〜6。見本から切り替えた会社を除く)
  def form_signup_organizations
    @form_signup_organizations ||= signup_organizations - switched_organizations
  end

  def started_organization_ids
    @started_organization_ids ||= form_signup_organizations.empty? ? [] : started_ids_among(form_signup_organizations)
  end

  # ids の会社のうち、試用中に時間割を作った会社(個人の流れの「使い始めた」と同じ数え方)
  def started_ids_among(ids)
    from_logs = within_trial(ScheduleChangeLog.unscoped.joins(join_sql(:schedule_change_logs)), :schedule_change_logs, ids)
                  .where("schedule_change_logs.summary LIKE ?", SCHEDULE_CREATED_SUMMARY)
    from_slots = within_trial(ScheduleSlot.unscoped.joins("INNER JOIN rotation_groups ON rotation_groups.id = schedule_slots.rotation_group_id")
                             .joins(join_sql(:rotation_groups)), :schedule_slots, ids)
    from_records = within_trial(ScheduleRecord.unscoped.joins(join_sql(:schedule_records)), :schedule_records, ids)
    [ from_logs, from_slots, from_records ].flat_map { |scope| scope.distinct.pluck("organizations.id") }.uniq
  end

  # 現場ごとのデータは、ログイン中の現場で絞る決まり(SiteScoped)があるので、会社までは SQL で直接つなぐ
  def join_sql(table)
    "INNER JOIN sites ON sites.id = #{table}.site_id INNER JOIN organizations ON organizations.id = sites.organization_id"
  end

  # 表の名前は SQL の文字に埋め込まず Arel で組む(Brakeman が SQL への差し込みを疑わないように)
  def within_trial(scope, table, ids)
    created_at = Arel::Table.new(table)[:created_at]
    organizations = Organization.arel_table
    scope.where(organizations: { id: ids })
         .where(created_at.gteq(organizations[:created_at]).and(created_at.lteq(organizations[:trial_ends_at])))
  end

  def paid_count_among(ids)
    Organization.where(id: ids).where.not(stripe_subscription_id: [ nil, "" ])
                .where("subscription_status IS NULL OR subscription_status NOT IN (?)", UNPAID_STATUSES).count
  end

  def corporate_applications = CorporateApplication.not_test.where(created_at: time_range).count

  def build_steps(*rows)
    previous = nil
    rows.map do |key, label, count|
      rate = previous&.positive? ? (count * 100.0 / previous).round : nil
      previous = count
      Step.new(key:, label:, count:, rate:)
    end
  end

  # 申し込みの一覧(progress_for)から使う
  public :started_ids_among, :paid_registered?
end
