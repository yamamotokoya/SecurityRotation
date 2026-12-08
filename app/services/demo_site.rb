# 登録なしで触れる見本(紹介ページの「登録せずに見本を触ってみる」。ROADMAP 2-4)。
#
# 申し込む前に「中を見てから決めたい」人が、メールアドレスもパスワードも入れずに、見本の現場で
# 出勤を選ぶ → 配置から時間割まで作る → 共有リンクでスタッフのスマホでの見え方を見る、までを試す。
#
# ■ 作り(訪問者ごとに使い捨て)
# - 紹介ページのボタン(POST /demo。DemosController)で、訪問者ごとに見本の会社・現場・ログインできる人を
#   1つずつ作り、その人をログインさせる。ほかの訪問者の見本とは会社が別なので、互いの操作は見えない
#   (会社・現場の絞り込みは本物の会社と同じ。OrganizationScoped・SiteScoped)
# - 見本の会社は Organization#demo?(demo_expires_at が入っている)。Organization::DEMO_HOURS 時間で消える。
#   ログインの cookie も同じ時刻で切れる。期限を過ぎて開いたら、ログインを外して紹介ページへ戻す(Authentication)
# - 消すのは DestroyExpiredDemosJob(15分ごと。期限切れが無くなるまで〔1回 DESTROY_TIME_LIMIT まで〕、1社ずつ間をあけて。
#   消せなかった会社はあとに回す)。
#   「見本を終える」を押したとき・見本のまま本物のアカウントでログインするときなどは、その場で消す
# - 消すときは会社を lock してから、まだ見本かを確かめ直す(同じときに「この続きから使う」で切り替えた会社は消さない)
# - ログインできる人のメールアドレスは demo-<乱数>@demo.invalid(.invalid は届かない決まりのドメイン)。
#   パスワードは乱数で、誰も知らない。このアドレスあてのメールは送る直前に捨てる(DemoMailInterceptor)
# - 入れた内容は、何もしなければ期限で消える
#
# ■ この続きから使う(見本 → 自分の試用への切り替え。2026-12-08 作り手の決め。くわしくは DemoSwitch の先頭)
# - 見本の帯の「この続きから使う（2週間無料）」から、切り替えの画面(DemoSwitchesController)へ。
#   メールアドレス・パスワード・規約への同意と、現場名・始業・終業を入れると、この見本の会社がそのまま
#   本物の個人の会社(試用中)になる。見本のデータは引き継ぐ(「見本のスタッフと出勤の記録を消す」が最初は入で、
#   入なら配置場所・ローテーション・資格は残し、架空のスタッフ・出勤・時間割・共有リンク・メモなどを消す)
# - 期限を過ぎた見本は切り替えない(見本を終えて、ふつうの申し込みへ案内する)
# - 個人の申し込みが閉じているとき(signup_enabled? が false)は出さない(帯は今までどおり法人の申し込みへ)
# - 見本のまま申し込みの画面(/signup)・法人の申し込みの画面(/apply)を開いたときも、見本を消さずに切り替えの画面へ回す。
#   空から始めたい人は、切り替えの画面の「見本を使わずに申し込む」で見本を消してから /signup へ
# - /numbers では、切り替えの画面を開いた(page「demo_switch_page」。見本ごとに1回)と、
#   切り替えた(会社の signup_source が DemoSwitch::SOURCE)を数える(Funnel の先頭)
#
# ■ 使える画面(ApplicationController の DEMO_ALLOWED_ACTIONS。並べた画面だけを使える。新しい画面は既定で止まる)
# 使える: 自動配置・時間割・班・配置場所・スタッフ(貼り付けでの登録も)・資格・NGペア・その日のメモ・日付の切り替え・
#   共有リンク・使い方。作れる数は DemoLimited の上限まで(スタッフ40人・配置場所20か所など)
# 止める: 支払い・会社の設定(ログインできる人の追加を含む)・パスワード・メールの確認・名簿の写真の読み取り・
#   CSV の取り込み・記録と CSV の書き出し・トラブル報告・スタッフからの報告・現場のルール・使っている人の声・
#   サンプルデータの出し入れ・法人の申し込み。使えない画面へのボタン・リンクは、見本のときは出さない
# - 見本でログインしたまま、ログイン・メールの確認のリンク・パスワード・案内メールを止める・申し込み・法人の申し込みの
#   画面を開いたら、見本を終えて(消して)からその画面を出す(先読みでは消さない。見本の画面では Turbo の先読みを切る)
#
# ■ 作りすぎ・ロボットへの備え(DemosController)
# - POST だけで始める(ロボットや先読みでは作らない)。ブラウザの種類がロボットなら作らない
# - 同じ IP アドレスから1時間に RATE_PER_IP 回まで(rate_limit)。全体で10分に RECENT_LIMIT 回まで、
#   見本の数(期限を過ぎてまだ消していない分も含む)は ACTIVE_LIMIT までで、超えたら「混み合っています」と出して
#   申し込みへ案内する。この理由で断った回数は /numbers に出す(DailyPageVisit の page「demo_busy」。
#   同じ IP からの回数の制限で断った分は、ロボットや連打なので数えない)
# - 見本で開ける日付は今日の前後7日まで(ApplicationController::DEMO_DATE_RANGE_DAYS)。日付ごとにできる
#   出勤・時間割・共有リンクの数が、日付の数で頭打ちになる。その日のメモは見本ごとに DemoLimited の上限
# - 紹介ページのボタンには、申し込みと同じロボット除けの見えない入力欄(website)を付ける。入っていたら作らない
#
# ■ 見本の中身(警備の、大型施設の例。実在の施設・会社の名前は使わない)
# - 配置場所7か所・班3つ: 班「正面・東ゲート」(正面ゲート2人〔重要・A以上1人〕・東ゲート・案内所)、
#   班「駐車場」(入口・出口)、班「防災センター・搬入口」(防災センター〔重要・防災センター要員1人〕・
#   搬入口〔交通誘導の資格者1人〕)。
#   必要な人数は合わせて8人
# - スタッフ15人(社員番号 M01〜M15)。最初は12人が出勤で、3人が休み(1人を出勤にするのが最初の手順)。
#   評価は S 2人・A 4人・B 4人・C 4人・D 1人。S・D は手動で固定し、A・B・C は出勤日数で決まる
#   (見本の現場の目安は A 20日・B 5日。過去の出勤の記録と、その日に入っていた配置場所〔1日1コマ〕を入れておく)
# - 資格2つ、NG ペア1組(A の高橋さんと D の井上さん)
# - 出勤と「必要」の配置場所は、今日と明日の分
# 業種を広げるときは、この一式を業種ごとに足す(今は警備の1つだけ)
class DemoSite
  EMAIL_DOMAIN = "demo.invalid"
  COMPANY_NAME = "見本警備".freeze
  SITE_NAME = "見本の現場（大型施設）".freeze
  GRADE_A_DAYS = 20
  GRADE_B_DAYS = 5

  ACTIVE_LIMIT = 200
  RECENT_LIMIT = 30
  RECENT_WINDOW = 10.minutes
  RATE_PER_IP = 5
  DESTROY_BATCH = 10
  # 消すジョブ1回で使ってよい時間(15分ごとに動くので、次の回と重ならないように)
  DESTROY_TIME_LIMIT = 5.minutes

  QUALIFICATIONS = {
    traffic: "交通誘導警備業務検定2級",
    disaster: "防災センター要員"
  }.freeze

  GATE_GROUP = "正面・東ゲート".freeze
  PARKING_GROUP = "駐車場".freeze
  CENTER_GROUP = "防災センター・搬入口".freeze

  POSTS = [
    { name: "正面ゲート", required_count: 2, rotation_type: "multi_post", rotation_group_code: GATE_GROUP, important: true, min_a_count: 1 },
    { name: "東ゲート", required_count: 1, rotation_type: "multi_post", rotation_group_code: GATE_GROUP },
    { name: "案内所", required_count: 1, rotation_type: "multi_post", rotation_group_code: GATE_GROUP },
    { name: "駐車場入口", required_count: 1, rotation_type: "multi_post", rotation_group_code: PARKING_GROUP },
    { name: "駐車場出口", required_count: 1, rotation_type: "multi_post", rotation_group_code: PARKING_GROUP },
    { name: "搬入口", required_count: 1, rotation_type: "multi_post", rotation_group_code: CENTER_GROUP, qualification: :traffic,
      staff_guide: "トラックの出入りを誘導します。出入りの予定は防災センターで確かめてください。" },
    { name: "防災センター", required_count: 1, rotation_type: "multi_post", rotation_group_code: CENTER_GROUP, important: true, qualification: :disaster,
      staff_guide: "監視カメラと無線の受け答えをします。交代のときは、引き継ぎの記録を読んでから入ります。" }
  ].freeze

  # [社員番号, 名前, 区分, 所属, 評価(S・D は手動で固定。A・B・C は過去の出勤日数で決まる), 過去の出勤日数, 資格, 最初は休み]
  STAFFS = [
    [ "M01", "佐藤 一郎", "社員", nil, "S", 40, [ :disaster ], false ],
    [ "M02", "鈴木 花子", "社員", nil, "S", 40, [ :traffic ], false ],
    [ "M03", "高橋 健", "社員", nil, "A", 25, [ :traffic ], false ],
    [ "M04", "田中 美咲", "社員", nil, "A", 25, [ :disaster ], false ],
    [ "M05", "伊藤 大輔", "社員", nil, "A", 22, [], false ],
    [ "M06", "渡辺 さくら", "アルバイト", nil, "A", 21, [], false ],
    [ "M07", "山本 翔", "アルバイト", nil, "B", 8, [ :traffic, :disaster ], false ],
    [ "M08", "中村 由紀", "アルバイト", nil, "B", 7, [], false ],
    [ "M09", "小林 拓也", "アルバイト", nil, "B", 6, [], true ],
    [ "M10", "加藤 恵", "アルバイト", nil, "B", 6, [], true ],
    [ "M11", "吉田 誠", "応援", "協力会社", "C", 2, [], false ],
    [ "M12", "山田 彩", "応援", "協力会社", "C", 0, [], false ],
    [ "M13", "佐々木 亮", "応援", "協力会社", "C", 1, [ :traffic ], false ],
    [ "M14", "松本 陽子", "アルバイト", nil, "C", 3, [], true ],
    [ "M15", "井上 剛", "アルバイト", nil, "D", 30, [], false ]
  ].freeze

  NG_PAIR = [ "M03", "M15", "同じ配置場所にしない" ].freeze

  # 過去に出勤した日に入っていた配置場所(配置場所ごとの経験。自動配置で「経験のある人」を選ぶ元になる)
  HOME_POSTS = {
    "M01" => "防災センター", "M02" => "正面ゲート", "M03" => "正面ゲート", "M04" => "東ゲート", "M05" => "案内所",
    "M06" => "正面ゲート", "M07" => "搬入口", "M08" => "駐車場入口", "M09" => "東ゲート", "M10" => "駐車場出口",
    "M11" => "駐車場出口", "M13" => "搬入口", "M14" => "案内所", "M15" => "駐車場入口"
  }.freeze

  # 最初の手順で「出勤にしてみる」ように案内する人(最初は休みの人)
  def self.first_off_staff_name = STAFFS.find { |row| row[7] }[1]
  def self.initial_attending_count = STAFFS.count { |row| !row[7] }

  # 今、見本を新しく作れるか(同時に生きている数・直近の作った数)
  # 同時の数には、期限を過ぎてまだ消していない見本も入れる(消すのが追いつかないときに溜めない)
  def self.available?(now: Time.current)
    Organization.demos.count < ACTIVE_LIMIT &&
      Organization.demos.where(created_at: (now - RECENT_WINDOW)..).count < RECENT_LIMIT
  end

  # 見本の会社を1つ作り、ログインできる人(User)を返す
  def self.create!(now: Time.current, date: Date.current)
    new(now:, date:).create!
  end

  # 見本の会社を消す(現場・名簿・時間割・ログインの記録も一緒に)。見本でない会社は消さない。
  # 会社を lock して読み直してから確かめる。そのあいだに切り替えた(DemoSwitch)会社は消さずに false を返す。
  # もうほかで消されていたときも false
  def self.destroy!(organization)
    raise ArgumentError, "見本ではない会社は消しません" unless organization.demo?

    Current.set(site: nil, tenant_required: nil) do
      organization.with_lock do
        next false unless organization.demo?

        organization.destroy!
        true
      end
    end
  rescue ActiveRecord::RecordNotFound
    false
  end

  # 期限を過ぎた見本を、古い順に、無くなるまで(または time_limit 秒まで)消す。1社ずつ別々に消し、
  # 合間に pause 秒休む(SQLite の書き込みを長くふさがないため)。batch 社ずつ読み出す。消した数を返す。
  # 消せなかった会社は、期限を今にずらしてあとに回す(同じ会社で毎回止まらない。この回のうちは二度試さない)
  def self.destroy_expired!(batch: DESTROY_BATCH, pause: 0.5, time_limit: DESTROY_TIME_LIMIT)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    out_of_time = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) - started >= time_limit }
    destroyed = 0
    tried = 0
    failed_ids = []
    until out_of_time.call
      targets = Organization.demos.where(demo_expires_at: ..Time.current).where.not(id: failed_ids)
                            .order(:demo_expires_at, :id).limit(batch).to_a
      break if targets.empty?

      targets.each do |organization|
        break if out_of_time.call

        sleep(pause) if tried.positive? && pause.positive?
        tried += 1
        begin
          destroyed += 1 if destroy!(organization)
        rescue StandardError => e
          Rails.error.report(e, context: { organization_id: organization.id })
          failed_ids << organization.id
          postpone(organization)
        end
      end
    end
    destroyed
  end

  def self.postpone(organization)
    Organization.demos.where(id: organization.id).update_all(demo_expires_at: Time.current)
  rescue StandardError => e
    Rails.error.report(e, context: { organization_id: organization.id })
  end
  private_class_method :postpone

  # /numbers に出す見本の数(DailyPageVisit の page「demo」「demo_schedule」。1回で1人)
  def self.count!(page, date: Date.current)
    DailyPageVisit.upsert({ date:, page:, source: DailyPageVisit::INTERNAL, utm_source: "", visitors: 1, views: 1 },
                          unique_by: :index_daily_page_visits_unique,
                          on_duplicate: Arel.sql("visitors = visitors + 1, views = views + 1"))
  rescue StandardError => e
    Rails.error.report(e, handled: true, context: { page: })
    nil
  end

  def initialize(now:, date:)
    @now = now
    @date = date
  end

  def create!
    ActiveRecord::Base.transaction do
      organization = Organization.create!(name: COMPANY_NAME, plan: "personal", demo_expires_at: @now + Organization::DEMO_HOURS.hours)
      site = organization.sites.create!(name: SITE_NAME, grade_a_days: GRADE_A_DAYS, grade_b_days: GRADE_B_DAYS)
      user = organization.users.create!(
        email_address: "demo-#{SecureRandom.hex(12)}@#{EMAIL_DOMAIN}", password: SecureRandom.base58(40), role: "admin",
        # 見本では、メールの確認の帯・はじめにやることの一覧・使っている人の声の欄・案内メールを出さない
        email_verified_at: @now, onboarding_dismissed_at: @now, feedback_dismissed_at: @now, trial_mails_stopped_at: @now
      )
      Current.set(site:, tenant_required: true) { load_data!(site) }
      user
    end
  end

  private

  def load_data!(site)
    qualifications = QUALIFICATIONS.transform_values { |name| Qualification.create!(name:) }

    posts = POSTS.map do |attrs|
      # 見本の配置場所はどれも毎日使うので、基本の配置場所にしておく(前後の日を開いても「必要」が入っている)
      post = Post.create!(attrs.except(:qualification).merge(base_post: true))
      if attrs[:qualification]
        post.post_qualification_requirements.create!(qualification: qualifications.fetch(attrs[:qualification]), required_count: 1)
      end
      post
    end
    activations = posts.flat_map { |post| [ @date, @date + 1 ].map { |day| { post_id: post.id, active_date: day, created_at: @now, updated_at: @now } } }
    PostActivation.insert_all!(activations)

    staffs = STAFFS.map do |number, name, type, branch, grade, _days, quals, _off|
      Staff.create!(employee_number: number, name:, staff_type: type, branch_name: branch,
                    grade_override: (grade if %w[S D].include?(grade))).tap do |staff|
        quals.each { |key| staff.staff_qualifications.create!(qualification: qualifications.fetch(key)) }
      end
    end

    # 過去の出勤(評価 A・B・C の元)と、今日・明日の出勤。1日おきに出勤した形にする
    histories = STAFFS.zip(staffs).flat_map do |(_, _, _, _, _, days, _, off), staff|
      past = (1..days).map { |n| @date - (n * 2) + 1 }
      today = off ? [] : [ @date, @date + 1 ]
      (past + today).map { |day| { site_id: site.id, staff_id: staff.id, work_date: day, created_at: @now, updated_at: @now } }
    end
    WorkHistory.insert_all!(histories)

    # 過去の出勤の日の時間割(1日1コマ)。配置場所ごとの経験として数える(ScoreBook#experience)
    groups = posts.to_h { |post| [ post.name, RotationGroup.for_post!(post) ] }
    posts_by_name = posts.index_by(&:name)
    start_time = Time.zone.parse("08:00")
    end_time = Time.zone.parse("17:00")
    slots = STAFFS.zip(staffs).flat_map do |(number, _, _, _, _, days), staff|
      home = HOME_POSTS[number]
      next [] unless home

      (1..days).map do |n|
        { rotation_group_id: groups.fetch(home).id, post_id: posts_by_name.fetch(home).id, staff_id: staff.id,
          work_date: @date - (n * 2) + 1, start_time:, end_time:, slot_type: ScheduleSlot.slot_types[:duty], created_at: @now, updated_at: @now }
      end
    end
    ScheduleSlot.insert_all!(slots)

    by_number = staffs.index_by(&:employee_number)
    staff_number, ng_number, reason = NG_PAIR
    NgPair.create!(staff: by_number.fetch(staff_number), ng_staff: by_number.fetch(ng_number), reason:)
  end
end
