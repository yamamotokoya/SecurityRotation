class RotationGroupsController < ApplicationController
  before_action :set_rotation_group, only: %i[show edit update destroy generate_schedule edit_settings update_settings update_time_slot add_staff swap_staff_schedules set_staff_override edit_sequence update_sequence overview]

  # 時間割のコマを変える操作は、変更の記録に残す(ScheduleChangeRecording)
  include ScheduleChangeRecording
  # 時間割の表を、自動配置の画面と同じ順に並べる
  include RotationDisplayOrder
  # 見本(DemoSite の先頭)で初めて時間割を作ったら、/numbers の「見本で時間割を作った」に1人足す
  before_action :remember_demo_without_schedule, only: %i[generate_schedule generate_by_code]
  after_action :count_demo_first_schedule, only: %i[generate_schedule generate_by_code]
  record_schedule_changes(only: :generate_schedule, always: true) { "班「#{@rotation_group.name}」の時間割の作成" }
  record_schedule_changes(only: :generate_by_code, always: true) { "時間割の一括作成" }
  record_schedule_changes(only: :update_settings) { "班「#{@rotation_group.name}」の交代時間・始業・終業の変更" }
  record_schedule_changes(only: :update_time_slot) { "班「#{@rotation_group.name}」のコマの交代時間の変更" }
  record_schedule_changes(only: :update_sequence) { "班「#{@rotation_group.name}」のローテーション順の変更" }
  record_schedule_changes(only: :set_staff_override) { "班「#{@rotation_group.name}」の例外配置" }
  record_schedule_changes(only: :add_staff) { "班「#{@rotation_group.name}」にスタッフを追加" }
  record_schedule_changes(only: :swap_staff_schedules) { "2人の担当を丸ごと入れ替え" }
  record_schedule_changes(only: :update) { "班「#{@rotation_group.name}」の変更" }
  record_schedule_changes(only: :destroy) { "班「#{@rotation_group.name}」の削除" }

  # ★ 修正: 単独交代・固定配置のポストにも内部管理用に専用のRotationGroupが
  # 自動的に作られるが、これらはユーザーが「グループ」として意識して管理する
  # 対象ではない(配置場所一覧の方で個別に管理する)。一覧には本来の循環
  # グループ(multi_post)だけを表示する。
  def index
    @rotation_groups = RotationGroup.multi_post.order(:name)
  end

  # 班をまたぐ休憩回し(現場ごと)。休憩回しの人が自分の班の中だけで入るか(標準)、
  # ほかの班の休憩にも入るか(小さい現場向け)。次に時間割を作るときから使う
  def relief_mode
    shared = params[:shared_relief] == "1"
    Current.site.update!(shared_relief: shared)
    mode = shared ? "ほかの班の休憩にも入る" : "自分の班の中だけで入る"
    redirect_to rotation_groups_path(anchor: "relief-mode"), notice: "班をまたぐ休憩回しを「#{mode}」にしました。次に時間割を作るときから使います。"
  end

  def show
    @board = build_board(@rotation_group)
    @stay_warnings = SharedReliefScheduler.stay_warnings([ @rotation_group ], Current.work_date)
    @rest_summary = RestSummary.new(Current.work_date)
    @ng_pairs_json = ng_pairs_json
    @unassigned_staffs = Staff.attending_and_unassigned_on(Current.work_date)
  end

  # ★ 追加：ローテーショングループ一覧の「詳細」から遷移する、パターンの
  # 基本情報(種別・時間設定)と担当ポストだけを確認できる簡易画面。
  # show(時間割マトリクス)は、まだ一度も時間割を生成していないパターンだと
  # 何も表示できず分かりにくいため、「ただ担当ポストを確認したいだけ」の
  # 用途にはこちらを使う。候補登録ベースのcandidate_postsを使うので、
  # 本日アクティブかどうかに関係なく正しい構成が見える。
  def overview
    @candidate_posts = @rotation_group.candidate_posts.order(:name)
  end

  # ★ 追加：全グループの時間割マトリクスを1画面にまとめて表示する
  # 「自動配置画面 → 一括生成」の遷移先。グループごとに個別のページを
  # 見に行かなくても、その場で全体を確認できるようにするため。
  #
  # ★ 修正：時間割作成後に新しく配置場所を登録すると、その場所専用の
  # RotationGroupが(担当ポストの同期処理により)即座に作られるが、本日
  # 「必要」にトグルして一括生成をかけ直すまでは時間割が存在しない。
  # このグループもそのまま一覧に出してしまうと「時間割データがまだ
  # ありません」という空のカードが並んでしまう。本日必要なポストを
  # 1つも含まないグループはこの画面には出さない
  # (rotation_groups#index の方はグループ管理用なので引き続き全件出す)。
  # 表の見せ方は「人ごと」が基本(1人の1日を縦に読む。編集もこちら)。人ごとの表で配置場所の名前を押すと、
  # その配置場所だけの時間割(?post_id=。縦に時刻・その配置場所に入る人。見るだけ)を出す。
  # 班ごとの「場所ごと」の表は ?view=place で開ける(画面に切り替えのボタンは出さない。班長の声:「場所ごとの表は要らないかも」)
  BOARD_VIEWS = %w[person place].freeze

  def board
    @view = params[:view] == "place" ? "place" : "person"
    @post = Post.find_by(id: params[:post_id]) if @view == "person" && params[:post_id].present?
    active_post_ids = Post.active_on(Current.work_date).ids
    active_group_ids = RotationGroupPost.where(post_id: active_post_ids).distinct.pluck(:rotation_group_id)
    # ★ 追加: 過去の日付では「必要」設定が変わっていても、その日に実際に
    # 作成済みの時間割があるグループは表示する
    active_group_ids |= ScheduleSlot.where(work_date: Current.work_date).distinct.pluck(:rotation_group_id)
    groups = sort_groups_like_rotation(RotationGroup.where(id: active_group_ids).order(:name).to_a, Current.work_date)
    @boards = groups.map { |group| build_board(group) }
    @rest_summary = RestSummary.new(Current.work_date)
    @unshared_groups = SharedReliefScheduler.unshared_groups(@boards.map { |board| board[:rotation_group] }, Current.work_date)
    # 「配置場所は固定」の班の知らせ(休憩回しがいない・資格者がいない・刻みがそろわない。SharedReliefScheduler.stay_warnings)
    @stay_warnings = SharedReliefScheduler.stay_warnings(@boards.map { |board| board[:rotation_group] }, Current.work_date)
    @day_notes = DayNote.where(work_date: Current.work_date).order(:created_at)
    @ng_pairs_json = ng_pairs_json
    @unassigned_staffs = Staff.attending_and_unassigned_on(Current.work_date)
  end

  # ★ 追加：時間割画面の「未配属の出勤メンバー」欄からドラッグ&ドロップで
  # このグループへ加入させる。その場で時間割も作り直す。
  def add_staff
    staff = Staff.find_by(id: params[:staff_id])
    unless staff
      render json: { status: "error", message: "スタッフが見つかりません。" }, status: :not_found
      return
    end

    # 出勤が上限を超えた日に、まだ時間割の無い班へ入れると時間割を一から作ることになるので止める。
    # すでに時間割のある班への出し入れは、時間割の見直しなので止めない(AttendanceLimit の先頭)
    limit = AttendanceLimit.new
    if limit.exceeded? && !@rotation_group.slots_on(Current.work_date).exists?
      message = limit.exceeded_message("作成")
      flash[:alert] = message
      flash[:plan_guide] = AttendanceLimit::PLAN_GUIDE
      # 案内は読み直したあとのフラッシュで1回だけ出す(画面の側は plan_guide があれば alert を出さない)
      render json: { status: "error", message:, plan_guide: AttendanceLimit::PLAN_GUIDE }, status: :unprocessable_entity
      return
    end

    @rotation_group.add_staff_on!(Current.work_date, staff)
    RotationScheduleGenerator.new(@rotation_group, assignments: Current.work_day.assignments).call

    render json: { status: "success" }
  end

  # ★ 追加：時間割マトリクスの列見出し（スタッフ名）をドラッグ&ドロップした
  # ときに、個々のコマではなく2人のその日のローテーションを丸ごと入れ替える。
  # staff_a はこのグループ、staff_b は target_group_id のグループ(省略時は同じ
  # グループ)の人。中身は StaffDaySwap。
  def swap_staff_schedules
    target_group = params[:target_group_id].present? ? RotationGroup.find(params[:target_group_id]) : @rotation_group
    StaffDaySwap.new(date: Current.work_date, staff_a_id: params[:staff_a_id], group_a: @rotation_group,
                     staff_b_id: params[:staff_b_id], group_b: target_group).call

    render json: { status: "success" }
  rescue StaffDaySwap::Error, ActiveRecord::RecordInvalid => e
    render json: { status: "error", message: e.message }, status: :unprocessable_entity
  end

  # 循環グループの作成・編集。単独交代の配置場所を2カ所以上選んで組み合わせる
  def new
    @rotation_group = RotationGroup.new(rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                        end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
    load_cycle_post_choices
  end

  def edit
    return redirect_to(edit_settings_rotation_group_path(@rotation_group)) unless @rotation_group.multi_post?

    load_cycle_post_choices
  end

  def create
    @rotation_group = RotationGroup.new(cycle_params.merge(rotation_type: "multi_post"))
    save_cycle(:new, "班「%s」を作りました。")
  end

  def update
    return redirect_to(edit_settings_rotation_group_path(@rotation_group)) unless @rotation_group.multi_post?

    @rotation_group.assign_attributes(cycle_params)
    style_changed = @rotation_group.rotation_style_changed?
    save_cycle(:edit, "班「%s」を更新しました。")
    # 回り方を変えたら、その日の時間割も作り直す(札と中身を合わせる。時間割の設定の保存と同じ)。
    # 配置場所を入れ直すときにも作り直されるが、回り方だけ変えたときも確実に合わせる
    regenerate_schedule if style_changed && response.redirect?
  end

  def destroy
    RotationGroup.transaction do
      disband_member_posts!(@rotation_group)
      @rotation_group.destroy
    end
    redirect_to rotation_groups_url, notice: "班を削除しました。担当していた配置場所は単独交代に戻しました。"
  end

  # 班ごとの時間割の作成。出勤が上限を超えた日(無料プランで、お試し中に上限を超えて出勤にしていた日など)は、
  # 一括生成(generate_by_code)・自動配置と同じ知らせで止める。
  # 設定の変更・例外配置のあとの作り直し(regenerate_schedule)は、すでにある時間割の見直しなので止めない
  def generate_schedule
    limit = AttendanceLimit.new
    if limit.exceeded?
      return redirect_to rotation_path, alert: limit.exceeded_message("作成"), flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    if params[:rotation_type].present?
      @rotation_group.update!(rotation_type: params[:rotation_type])
    end

    # ★ 追加: 新たに時間割を作成する操作なので、前回の例外配置は持ち越さない
    # (call_grouped_by_codeの一括生成と同じ考え方)
    @rotation_group.overrides_on(Current.work_date).destroy_all

    assignments = Current.work_day.assignments
    generator = RotationScheduleGenerator.new(@rotation_group, assignments: assignments)

    if generator.call
      redirect_to @rotation_group, notice: "配置ルールに基づいて1日の時間割を作成しました。"
    else
      redirect_to @rotation_group, alert: "時間割の作成に失敗しました。"
    end
  end

  # 自動配置画面からの一括生成。配置場所を rotation_group_code（無い場合は
  # ポスト単位）ごとにグループ分けし、コードごとに独立した RotationGroup へ
  # それぞれ時間割を作成する。既存の同名グループがあれば、その時間設定
  # （交代時間・始業/終業時刻）は維持したまま中身だけ作り直す。
  def generate_by_code
    limit = AttendanceLimit.new
    if limit.exceeded?
      return redirect_to rotation_path, alert: limit.exceeded_message("作成"), flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    results = RotationScheduleGenerator.call_grouped_by_code(assignments: Current.work_day.assignments,
                                                             standby: Current.work_day.standby_groups)

    if results.empty?
      redirect_to rotation_path, alert: "配置場所またはスタッフが登録されていないため、時間割を作成できませんでした。"
      return
    end

    failed = results.reject { |r| r[:success] }
    if failed.empty?
      redirect_to board_rotation_groups_path,
        notice: "班ごとに#{results.size}件の時間割を作成しました。班ごとの交代時間・始業/終業時刻は各班の時間割画面から調整できます。"
    else
      names = failed.map { |r| r[:group]&.name }.compact.join("、")
      redirect_to board_rotation_groups_path, alert: "一部の班で時間割の作成に失敗しました: #{names}"
    end
  end

  # 基本設定（1コマの交代時間・始業/終業時刻）だけを編集する簡易画面
  def edit_settings
  end

  def update_settings
    was_overnight = @rotation_group.crosses_midnight?
    if @rotation_group.update(rotation_group_settings_params)
      notice = case regenerate_schedule
                when true  then "時間割の設定を更新し、時間割に反映しました。"
                when false then "時間割の設定は更新しましたが、時間割の再作成に失敗しました。"
                else            "時間割の設定を更新しました。"
      end

      redirect_to url_from(params[:return_to]) || @rotation_group, notice: notice, alert: (overnight_alert(@rotation_group) unless was_overnight)
    else
      render :edit_settings, status: :unprocessable_entity
    end
  end

  # 時間割の特定のコマ（開始時刻）だけ交代時間を変更する。
  # 例外ルール（RotationGroupTimeRule）として保存し、それ以外の時間帯は
  # 基本の交代時間のまま、以降のコマは自動的に時間がズレて再計算される。
  def update_time_slot
    # ★ 追加：全グループ時間割画面(board)から編集した場合は、そちらへ戻す
    redirect_target = url_from(params[:return_to]) || @rotation_group

    new_duration = params[:slot_duration_minutes].to_i
    # 列の見出しの時刻(「02:00」か夜勤の翌日の「翌02:00」)。交代時間の例外ルールは班の定義なので時刻だけで持つ
    start_time, next_day = ShiftClock.parse(params[:start_time])

    if start_time.nil? || new_duration <= 0
      redirect_to redirect_target, alert: "交代時間の指定が正しくありません。"
      return
    end
    if new_duration < RotationGroup::MIN_SLOT_MINUTES
      redirect_to redirect_target, alert: "交代の間隔は#{RotationGroup::MIN_SLOT_MINUTES}分以上にしてください。"
      return
    end

    existing_rule = @rotation_group.rotation_group_time_rules.detect do |rule|
      rule.start_time.strftime("%H:%M") == start_time.strftime("%H:%M")
    end

    if new_duration == @rotation_group.slot_duration_minutes
      # 基本の交代時間と同じ値に戻した場合は、例外ルールを削除して基本設定に戻す
      # ★ 修正: existing_rule.destroy! だと @rotation_group.rotation_group_time_rules
      # の読み込み済みキャッシュ(このアクション冒頭のdetectで既にロード済み)から
      # 削除済みレコードが取り除かれず、直後のregenerate_scheduleが「もう存在しない
      # はずの例外ルール」を使い続けてしまう(以降のコマの時間がズレて表示が消える
      # 不具合の原因だった)。association経由のdestroyならキャッシュも同期される。
      @rotation_group.rotation_group_time_rules.destroy(existing_rule) if existing_rule
    else
      end_time = start_time + new_duration.minutes
      if existing_rule
        existing_rule.update!(slot_duration_minutes: new_duration, end_time: end_time)
      else
        @rotation_group.rotation_group_time_rules.create!(
          start_time: start_time,
          end_time: end_time,
          slot_duration_minutes: new_duration
        )
      end
    end

    label = "#{ShiftClock.label(ShiftClock.with_next_day(start_time, next_day))}〜のコマ"
    case regenerate_schedule
    when false
      redirect_to redirect_target, alert: "#{label}を#{new_duration}分交代に変更しましたが、時間割の再作成に失敗しました。"
    else
      redirect_to redirect_target, notice: "#{label}を#{new_duration}分交代に変更し、時間割に反映しました。"
    end
  rescue ActiveRecord::RecordInvalid => e
    redirect_to redirect_target, alert: "交代時間の変更に失敗しました: #{e.message}"
  end

  # ✎ で選べる、配置場所の無い例外(休憩・待機)
  OFF_DUTY_OVERRIDES = %w[rest standby].freeze

  # ★ 追加：基本は巡回順序通りの時間割だが、特定のスタッフ・特定の時間帯
  # だけ例外の配置場所に固定したい場合に使う。ScheduleOverrideとして
  # 永続化するので、以降このグループの時間割を作り直すたび
  # （一括生成・設定変更・巡回順序変更など）に毎回この配置場所が適用される。
  # post_id が空の場合は例外を解除し、通常の巡回順序に戻す。
  def set_staff_override
    redirect_target = url_from(params[:return_to]) || @rotation_group

    staff_id = params[:staff_id].to_i
    # 夜勤の翌日のコマは「翌02:00」で送られてくる。例外配置には翌日かどうかも残す(ShiftClock の先頭)
    start_time, next_day = ShiftClock.parse(params[:start_time])
    # post_id パラメータの値は4通り: 空("") = 解除, "rest" = 休憩に固定,
    # "standby" = 待機に固定(余った人の休憩のコマを待機にするときなど), それ以外 = その配置場所IDに固定
    raw_value = params[:post_id].presence

    # 抜けた元の配置場所を埋めるか(fill_original: "1" = 埋める、"0" = 空けたまま。ScheduleOverride の先頭)。
    # 無いときは、すでにある例外の値を残す(新しい例外なら今までどおり = nil)
    fill_original = { nil => nil, "1" => true, "0" => false }.fetch(params[:fill_original].presence, :invalid)

    # 配置場所は今の現場のもの、スタッフは今の会社のものだけを受け付ける(知らない値・ほかの現場や会社の ID は通さない)
    to_post = raw_value && !OFF_DUTY_OVERRIDES.include?(raw_value)
    post = Post.find_by(id: raw_value) if to_post && raw_value.match?(/\A\d+\z/)
    if staff_id.zero? || start_time.nil? || !Staff.exists?(id: staff_id) || (to_post && post.nil?) || fill_original == :invalid
      redirect_to redirect_target, alert: "例外配置の指定が正しくありません。"
      return
    end

    existing = @rotation_group.overrides_on(Current.work_date).find_by(staff_id: staff_id, start_time: start_time)

    if raw_value.nil?
      @rotation_group.schedule_overrides.destroy(existing) if existing
    else
      attrs = OFF_DUTY_OVERRIDES.include?(raw_value) ? { slot_type: raw_value.to_sym, post_id: nil } : { slot_type: :duty, post_id: post.id }
      attrs[:next_day] = next_day
      # 埋めるか空けたままかは、"1"・"0" が送られたときだけ変える(送られなければ、前に決めた値をそのまま残す)
      attrs[:fill_original] = fill_original if params[:fill_original].present?
      existing ? existing.update!(attrs) : @rotation_group.schedule_overrides.create!(attrs.merge(staff_id: staff_id, start_time: start_time, work_date: Current.work_date))
    end

    label = "#{ShiftClock.label(ShiftClock.with_next_day(start_time, next_day))}〜のコマ"
    case regenerate_schedule
    when false
      redirect_to redirect_target, alert: "#{label}の例外配置を保存しましたが、時間割の再作成に失敗しました。"
    else
      notice =
        case raw_value
        when nil  then "#{label}の例外配置を解除し、通常のローテーション順に戻しました。"
        when "rest" then "#{label}を例外の休憩に変更しました。"
        when "standby" then "#{label}を待機に変更しました。"
        else "#{label}を例外の配置場所に変更しました。"
        end
      notice += { true => "元の配置場所には、誰かが代わりに配置につきます（入れる人がいるとき）。", false => "元の配置場所には、この時間は誰も配置につきません。" }.fetch(fill_original, "") if raw_value
      # ★ 追加：例外配置を差し込んだ結果、その配置場所のその時間帯の人数が
      # 必要人数と過不足していないかをチェックし、あれば別途警告する
      # (休憩・待機への例外には必要人数の概念が無いのでチェック対象外)。
      warning = (raw_value.present? && !OFF_DUTY_OVERRIDES.include?(raw_value)) ? staffing_mismatch_message(post.id, start_time, next_day) : nil
      redirect_to redirect_target, notice: notice, alert: warning
    end
  rescue ActiveRecord::RecordInvalid => e
    redirect_to redirect_target, alert: "例外配置の変更に失敗しました: #{e.message}"
  end

  # ★ 追加: 循環の並び順（「ポストA→ポストB→休憩→ポストC」のように、休憩を
  # 好きな位置に挟んだ巡回順）を編集する画面。
  def edit_sequence
    @sequence_items = @rotation_group.normalized_sequence_items
    @posts_by_id = @rotation_group.candidate_posts.index_by(&:id)
  end

  def update_sequence
    redirect_target = url_from(params[:return_to]) || @rotation_group

    @rotation_group.sequence_items = parse_sequence_params(params[:sequence_items])

    if @rotation_group.save
      case regenerate_schedule
      when false
        redirect_to redirect_target, alert: "ローテーション順は更新しましたが、時間割の再作成に失敗しました。"
      else
        redirect_to redirect_target, notice: "ローテーション順を更新しました。"
      end
    else
      @sequence_items = @rotation_group.normalized_sequence_items
      @posts_by_id = @rotation_group.candidate_posts.index_by(&:id)
      render :edit_sequence, status: :unprocessable_entity
    end
  end

  private

  # 見本には過去の日の時間割(経験の元)が入っているので、時間割を作ったかは、時間割の作成の記録
  # (ScheduleChangeLog。Funnel の「使い始めた」と同じ見分け方)で見る。作れたかは、その日のコマで見る
  def remember_demo_without_schedule
    @demo_without_schedule = demo_organization.present? &&
      !ScheduleChangeLog.where("summary LIKE ?", Funnel::SCHEDULE_CREATED_SUMMARY).exists?
  end

  def count_demo_first_schedule
    DemoSite.count!("demo_schedule") if @demo_without_schedule && ScheduleSlot.where(work_date: Current.work_date).exists?
  end

  # フォームから送られてくる並び順（<li>内のhidden inputがDOM順のまま
  # 送信される）を、rotation_sequenceに保存するJSON配列の形に変換する。
  # 例: ["post_3", "rest", "post_5"]
  #  -> [{"type"=>"post","post_id"=>3}, {"type"=>"rest"}, {"type"=>"post","post_id"=>5}]
  def parse_sequence_params(raw_entries)
    Array(raw_entries).filter_map do |entry|
      if entry == "rest"
        { "type" => "rest" }
      elsif entry.to_s.start_with?("post_")
        post_id = entry.delete_prefix("post_").to_i
        { "type" => "post", "post_id" => post_id } if post_id.positive?
      end
    end
  end

  # ★ 追加：グループを削除しても担当ポスト自身の rotation_type /
  # rotation_group_code はそのままだったため、次に一括生成やポスト編集で
  # 同期が走った瞬間に同名のグループが復活してしまい、「削除したのに
  # 自動配置画面にまだ残っている・また時間割が作られる」ように見える
  # 不具合があった。削除前に、担当していた各ポストを単独交代へ戻して
  # (このグループとの紐付けを切って)から削除する。
  def disband_member_posts!(rotation_group)
    # ★ 修正: 担当ポストとしてリンクされていなくても、このパターンを現在
    # 選択中のポストは単独交代に戻す(残すと次の一括生成でグループが復活する)
    posts = rotation_group.posts.to_a
    if rotation_group.multi_post?
      posts |= Post.where(rotation_type: "multi_post", rotation_group_code: rotation_group.name).to_a
    end

    posts.each do |post|
      post.update!(rotation_type: "single_post")

      RotationGroup.find_or_create_by!(name: post.name) do |g|
        g.rotation_type = "single_post"
        g.start_time = Time.zone.parse("08:00")
        g.end_time = Time.zone.parse("17:00")
        g.slot_duration_minutes = 30
      end.post_ids |= [ post.id ]
    end
  end

  # 選んだ配置場所をこの循環グループに入れ、外した配置場所は単独交代に戻す。
  # 名前を変えたときも、配置場所側のグループ名をここで揃える
  def save_cycle(form, notice)
    old_name = @rotation_group.name_in_database
    was_overnight = @rotation_group.persisted? &&
      RotationGroup.new(start_time: @rotation_group.start_time_in_database, end_time: @rotation_group.end_time_in_database).crosses_midnight?
    @rotation_group.chosen_posts = Post.for_rotation.where(id: Array(params.dig(:rotation_group, :post_ids)).compact_blank).to_a
    members_before = old_name ? Post.where(rotation_type: "multi_post", rotation_group_code: old_name).to_a : []

    skipped = []
    saved = RotationGroup.transaction do
      next false unless @rotation_group.save

      (members_before - @rotation_group.chosen_posts).each do |post|
        post.update!(rotation_type: "single_post")
        skipped |= PostGroupMembership.sync!(post)
      end
      @rotation_group.chosen_posts.each do |post|
        post.update!(rotation_type: "multi_post", rotation_group_code: @rotation_group.name)
        skipped |= PostGroupMembership.sync!(post)
      end
      true
    end

    if saved
      alerts = [ (overnight_alert(@rotation_group) unless was_overnight) ]
      # 出勤が上限を超えた日に、時間割を一から作らなかった班(PostGroupMembership の先頭)
      if skipped.any?
        alerts << "班「#{skipped.join('」「')}」の時間割は作っていません。#{AttendanceLimit.new.exceeded_message('作成')}"
        flash[:plan_guide] = AttendanceLimit::PLAN_GUIDE
      end
      redirect_to rotation_groups_path, notice: format(notice, @rotation_group.name), alert: alerts.compact.join.presence
    else
      load_cycle_post_choices
      render form, status: :unprocessable_entity
    end
  end

  # 循環グループに入れられる配置場所: 単独交代の配置場所と、このグループに入っている配置場所。
  # ほかの循環グループに入っている配置場所は、どこで使っているかを出して選べないようにする
  def load_cycle_post_choices
    own_name = @rotation_group.name_in_database
    posts = Post.for_rotation.where(rotation_type: %w[single_post multi_post]).order(:name).to_a
    # 選べるものを先に、ほかのグループで使っているものは後ろに並べる
    @cycle_posts = posts.sort_by.with_index { |post, i| [ post.in_cycle? && post.rotation_group_code != own_name ? 1 : 0, i ] }
    @chosen_post_ids = (@rotation_group.chosen_posts ||
      @cycle_posts.select { |post| own_name && post.rotation_group_code == own_name }).map(&:id)
  end

  # 終業が始業以前(日をまたぐ)の設定は夜勤として時間割を作る(決まりは ShiftClock の先頭)。
  # 打ち間違い(17:00〜08:00 など)に気付けるよう、新しく日をまたぐ設定になったときは注意の知らせを出す
  # (すでに夜勤の班の設定を保存し直したときは出さない)
  def overnight_alert(rotation_group)
    return unless rotation_group.crosses_midnight?

    note =
      if rotation_group.full_day?
        "開始時刻と終了時刻が同じなので、#{rotation_group.hours_label}の勤務として時間割を作ります。"
      else
        "終了時刻が開始時刻より前なので、#{rotation_group.hours_label}（翌日の#{rotation_group.end_time.strftime('%-H:%M')}まで・夜勤）として時間割を作ります。"
      end
    "#{note}日付は始まった日の時間割になります。打ち間違いでないか確かめてください。"
  end

  # ★ 追加：1グループぶんの時間割マトリクス表示に必要なデータをまとめて構築する
  # (show / board 両方から使う)
  #
  # ★ 修正: コマは編集中の日付(date)の分だけを表示する。配置場所の行は、
  # 現在の担当ポストに加えて「その日のコマに載っている配置場所」も含める
  # (過去の日付を見たとき、その後グループから外れた配置場所のコマが
  # 表示から漏れないようにするため)。
  def build_board(rotation_group, date = Current.work_date)
    # 夜勤の班は翌日のコマ(翌02:00 など)が後ろに来るよう、勤務日の中の時刻で並べる(ShiftClock の先頭)
    schedule_slots = rotation_group.slots_on(date).includes(:staff, :post).order(:start_time, :id).to_a
                                   .sort_by.with_index { |slot, i| [ slot.start_minute, i ] }
    posts = (rotation_group.posts.to_a + schedule_slots.filter_map(&:post)).uniq

    generator = RotationScheduleGenerator.new(rotation_group)
    # 列の時刻は「22:00」「翌02:00」の形(夜勤の翌日は「翌」付き。ShiftClock の先頭)。
    # 表示にも、コマ・例外配置との突き合わせにも、フォームで送る値にもこの形を使う
    time_slots = generator.time_slots.map do |s_time, e_time|
      [ ShiftClock.label(ShiftClock.slot_minute(s_time)), ShiftClock.label(ShiftClock.slot_minute(e_time)) ]
    end

    # 【重要】 group_by にすることで、同じポスト・同じ時間に複数人が入っていても潰れずに全員保持します
    slot_map = schedule_slots.group_by { |s| [ s.post_id, s.start_label ] }

    { rotation_group: rotation_group, posts: posts, schedule_slots: schedule_slots, time_slots: time_slots, slot_map: slot_map,
      cross_day_warnings: CrossDayOverlap.warnings(rotation_group, date, slots: schedule_slots) }
  end

  # ★ 修正：以前は NgPair.pluck(:ng_staff_id, :staff_id) で [ [ng_id, id], ... ] という
  # 配列を渡していたが、JS側(drag_controller.js)は { a:, b:, reason: } 形式を期待しており
  # 噛み合っていなかった(=NGペア警告が常に出ない状態だった)。自動配置画面(RotationsController)
  # と同じ形式に合わせる。
  def ng_pairs_json
    NgPair.all.map { |p| { a: p.staff_id, b: p.ng_staff_id, reason: p.reason } }.to_json
  end

  # 時間割にすでにコマが作成済みの場合のみ、現在の基本設定・例外ルールで作り直す。
  # 戻り値: 再作成した場合は成功可否(true/false)、そもそも未作成の場合は nil
  # 出勤の上限(AttendanceLimit)では止めない: 新しく作るのではなく、すでにある時間割の見直しなので(generate_schedule の先頭)
  def regenerate_schedule
    return nil unless @rotation_group.slots_on(Current.work_date).exists?

    RotationScheduleGenerator.new(@rotation_group, assignments: Current.work_day.assignments).call
  end

  # ★ 追加：例外配置を差し込んだ配置場所・時間帯について、再生成後の実際の
  # 配置人数がその配置場所の必要人数と一致しているかを確認する。
  # 一致していなければ過不足の内容を伝えるメッセージを返す（無ければnil）。
  def staffing_mismatch_message(post_id, start_time, next_day)
    post = Post.find_by(id: post_id)
    return nil unless post

    required = post.required_count.presence || 1
    actual = @rotation_group.slots_on(Current.work_date).where(post_id: post_id, start_time: start_time, next_day: next_day, slot_type: :duty).count
    return nil if actual == required

    time_label = ShiftClock.label(ShiftClock.with_next_day(start_time, next_day))

    if actual > required
      "「#{post.name}」の#{time_label}台は必要人数#{required}名に対して#{actual}名になり、#{actual - required}名過剰です。"
    else
      "「#{post.name}」の#{time_label}台は必要人数#{required}名に対して#{actual}名で、#{required - actual}名不足しています。"
    end
  end

  def set_rotation_group
    @rotation_group = RotationGroup.find(params[:id])
  end

  # 班の回り方(rotation_style)も受け取る。一覧にない値はモデルの検証で弾く(RotationGroup の先頭)
  def cycle_params
    params.require(:rotation_group).permit(:name, :start_time, :end_time, :slot_duration_minutes, :rotation_style)
  end

  def rotation_group_settings_params
    params.require(:rotation_group).permit(
      :start_time,
      :end_time,
      :slot_duration_minutes,
      :rotation_style
    )
  end
end
