class RotationsController < ApplicationController
  # 勤務を分けた現場は、勤務のタブで今の勤務(Current.site_shift)を決めて、その勤務の配置を見る・直す
  include ShiftScoped
  # 済んだ日は、配置も時間割も見るだけ(ドラッグでの名札の移動も断る。WorkDay.closed? の先頭)
  refuse_on_closed_day only: %i[daily_plan update]
  # ［配置から時間割まで作る］は時間割のコマを変えるので、変更の記録に残す(ScheduleChangeRecording)。
  # 記録の言葉は「時間割の〜作成」の形にする(Funnel::SCHEDULE_CREATED_SUMMARY で「時間割を作った」と数える)
  include ScheduleChangeRecording
  # D(要注意)の人を手動で重要な配置場所に入れたときの知らせ
  include CautionPlacementAlert
  # 見本(DemoSite の先頭)で初めて時間割を作ったら、/numbers の「見本で時間割を作った」に1人足す
  include DemoScheduleCounting
  count_demo_first_schedule_on only: :daily_plan
  record_schedule_changes(only: :daily_plan, always: true) { "配置と時間割の一括作成" }

  def show
    # 班が1つも無い場合は、最初の班を作成
    # (勤務を分けた現場は、ローテーションを勤務ごとの写しにするので作らない。RotationGroup の先頭)
    unless Current.site_shift
      @rotation_group = RotationGroup.first_or_create!(
        name: "本日のローテーション",
        start_time: Current.site.default_start_time,
        end_time: Current.site.default_end_time,
        slot_duration_minutes: 30
      )
    end

    # 登録した順(時間割の画面・共有画面の表もこの順にそろえる。RotationDisplayOrder)
    @posts = Post.active_on(Current.work_date).includes(:post_activations).order(:id)
    # 上の「その日の配置場所 ［編集］」で開くスイッチの一覧(配置場所の画面と同じもの)。
    # 基本の配置場所は上の active_on で埋めてあるので、その日の「必要」をまとめて読むだけ
    @switch_posts = Post.includes(:post_activations).to_a

    # 本日「出勤」登録されているスタッフのみを対象にする（未登録なら対象0人）
    @today_staffs = Staff.attending_on(Current.work_date)

    # ★ 追加: STEP1「本日必要な配置場所」・STEP2「出勤スタッフ」の完了状況を
    # この画面にカードで表示するための母数。実際の登録・切り替え作業は
    # 配置場所一覧・スタッフ一覧の各ページで行い、終わったらこの画面に戻る。
    @total_posts_for_rotation = Post.count
    @total_staffs = Staff.in_current_site.count

    @work_day = Current.work_day
    @assignments = @work_day.assignments
    @assignment_notes = @work_day.assignment_notes

    # ★ 追加: ポストカード・待機エリアで使うスタッフと評価をまとめて読み込む
    # (ポストごと・人ごとにSQLを発行しないため)
    # 待機(休憩回し)の一覧に出す人。配置したあとで出勤にした人も入れる(WorkDay#standby_staff_ids)
    @standby_ids = @assignments.present? ? @work_day.standby_staff_ids(@today_staffs.ids) : @work_day.unassigned_staff_ids.map(&:to_i)
    shown_staff_ids = @assignments.values.flatten.map(&:to_i) + @standby_ids
    @staffs_by_id = Staff.where(id: shown_staff_ids).index_by(&:id)
    @score_book = ScoreBook.new(@staffs_by_id.values, Current.work_date)
    @qualification_book = QualificationBook.new(@staffs_by_id.values)
    @requirements_by_post = QualificationBook.requirements_by_post(@posts.map(&:id))
    # 時間割を作る前に、班ごとの休憩の見込みと、偏りを縮める提案を出す
    if @assignments.present?
      @rest_forecast = RestForecast.new(@posts, @today_staffs, @assignments, standby: @work_day.standby_groups, date: Current.work_date,
                                                                             unassigned: @standby_ids)
    end

    # ★ 追加: 自動割り当て実行後に、配置場所一覧・スタッフ一覧で本日の
    # 必要/出勤状況を変更すると、@assignments(session)はその変更前の
    # ままになる。新しく「本日必要」になったポストは@assignmentsにキーが
    # 無いため、カード上は「配置0名・不足あり」と表示され、まるで割り当てに
    # 失敗したかのように見えてしまう(実際はまだ一度も割り当てを試みて
    # いないだけ)。再実行が必要なことが伝わるよう、ズレを検知しておく。
    @missing_steps = missing_steps_to_highlight
    # 配置場所の必要人数の合計より出勤者が少ないとき、時間割を作る前にもう一度知らせる
    @staff_shortage = staff_shortage(@posts, @today_staffs.count)
    # その日の時間割があれば、［配置から時間割まで作る］は作り直しになるので、押す前に確かめる
    @schedule_exists = ScheduleSlot.where(work_date: Current.work_date).exists?

    @assignments_stale = @assignments.present? &&
      @posts.any? { |post| !@assignments.key?(post.id.to_s) }

    if defined?(NgPair)
      pairs = NgPair.all.map do |p|
        { a: p.staff_id, b: p.ng_staff_id, reason: p.reason }
      end
      @ng_pairs_json = pairs.to_json
    else
      @ng_pairs_json = "[]"
    end
  end

  # 「配置から時間割まで作る」(ROADMAP 2-14)。自動配置と、班ごとの時間割の作成を続けて行う(DailyPlanBuilder#call)。
  # 毎朝押すのはこの1つ(以前の［自動で配置する］〈配置だけ〉は 2026-11-26 に外した。配置を直すときは、
  # この画面で名札を動かし、カードの下の［この配置で時間割を再作成する］〈RotationGroupsController#generate_by_code〉を押す)。
  # 配置をもう作った日は、このボタンは［配置を自動で組み直す］(白・畳んだ欄の中)として出し、手動で直した配置が消えることを確かめる。
  # 止まったとき(上限・配置場所か出勤者が無い)は、配置の画面へ戻して、何が足りないかを知らせる。
  # 作れたら時間割の画面へ。知らせは［この配置で時間割を作る］(RotationGroupsController#generate_by_code)に合わせる
  def daily_plan
    result = daily_plan_builder.call
    case result.status
    when :limit_exceeded
      redirect_to rotation_path, alert: result.message, flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    when :missing
      session[:allocation_missing] = { "site_id" => Current.site.id, "date" => Current.work_date.iso8601 }
      redirect_to rotation_path, alert: missing_for_allocation(result)
    else
      session.delete(:allocation_missing)
      redirect_to board_rotation_groups_path, **daily_plan_messages(result)
    end
  end

  # ★ 移動・入れ替え処理(編集中の日付の WorkDay を更新する)
  def update
    staff_id        = (params[:staff_id] || params[:slot_id]).to_i
    target_staff_id = params[:target_slot_id].presence&.to_i
    from_id         = params[:from_id].to_s
    to_id           = params[:to_id].to_s

    if staff_id.zero?
      render json: { status: "error", message: "対象のスタッフIDが不正です" }, status: :bad_request
      return
    end

    # 動かす人(入れ替えの相手も)は、その日に出勤している人だけ。勤務を分けた現場は、今の勤務(送られた shift)に出勤している人だけ
    # (別のタブで出勤を変えた・勤務を切り替えたあとの古い画面から、出勤していない人を配置に書かないように)
    if (message = not_attending_message([ staff_id, target_staff_id ]))
      render json: { status: "error", message: }, status: :unprocessable_entity
      return
    end

    # 保存済みデータ読み込み＆型整理（ポストIDは文字列、スタッフIDは数値）
    work_day    = Current.work_day
    assignments = work_day.assignments.transform_keys(&:to_s)
    unassigned  = work_day.unassigned_staff_ids.map(&:to_i)
    # 班ごとの待機メンバーの欄(data-drag-id="standby:班のID")へ手で入れた分
    standby     = work_day.standby_groups.transform_values { |ids| Array(ids).map(&:to_i) }
    standby_key = ->(p_id) { p_id.delete_prefix("standby:") if p_id.start_with?("standby:") }
    # 手で動かすときは、ほかの待機の人を今カードに出ている班に固定してから動かす
    # (固定しないと、1人動かしただけで、ほかの人の自動の振り分けまで変わってしまう)
    pin_current_standby!(work_day, assignments, standby)

    assignments.each do |post_id, staff_ids|
      assignments[post_id] = Array(staff_ids).map(&:to_i)
    end

    # 配置場所から休憩回し(待機)へ1人だけ移して、その配置場所が必要人数より少なくなるときは移さない。
    # 休憩回しの人の名札に重ねて入れ替えるのはよい(人数は減らない)。2026-11-27
    if (message = short_after_standby_move(assignments, staff_id, target_staff_id, from_id, to_id))
      render json: { status: "error", message: message }, status: :unprocessable_entity
      return
    end

    # 削除用ヘルパー関数
    remove_staff = lambda do |s_id, p_id|
      if (cluster = standby_key.(p_id))
        unassigned.delete(s_id)
        standby[cluster]&.delete(s_id)
      elsif p_id == "unassigned" || p_id.blank?
        unassigned.delete(s_id)
      elsif assignments[p_id]
        assignments[p_id].delete(s_id)
      end
    end

    # 追加用ヘルパー関数
    add_staff = lambda do |s_id, p_id|
      # 待機の人はどれか1つの班にだけ入れる
      standby.each_value { |ids| ids.delete(s_id) }
      if (cluster = standby_key.(p_id))
        unassigned << s_id unless unassigned.include?(s_id)
        (standby[cluster] ||= []) << s_id
      elsif p_id == "unassigned" || p_id.blank?
        unassigned << s_id unless unassigned.include?(s_id)
      else
        assignments[p_id] ||= []
        assignments[p_id] << s_id unless assignments[p_id].include?(s_id)
      end
    end

    # 交換（スワップ）判定
    if target_staff_id.present? && target_staff_id != staff_id
      remove_staff.call(staff_id, from_id)
      remove_staff.call(target_staff_id, to_id)

      add_staff.call(staff_id, to_id)
      add_staff.call(target_staff_id, from_id)
    else
      # 単体移動
      remove_staff.call(staff_id, from_id)
      add_staff.call(staff_id, to_id)
    end

    # ★ 追加: 動かした人の配置理由は「手動で変更」に置き換え、動かした
    # ポストの自動配置時の警告は、もう当てはまらないかもしれないので消す
    notes = work_day.assignment_notes.deep_dup
    moves = { staff_id => to_id }
    moves[target_staff_id] = from_id if target_staff_id.present? && target_staff_id != staff_id
    moves.each do |s_id, p_id|
      notes.each_value { |n| n["reasons"]&.delete(s_id.to_s) }
      next if p_id == "unassigned" || p_id.blank? || standby_key.(p_id)

      (notes[p_id] ||= { "reasons" => {}, "warnings" => [] })["reasons"][s_id.to_s] = [ "手動で変更" ]
    end
    [ from_id, to_id ].each { |p_id| notes[p_id]["warnings"] = [] if notes[p_id] }

    # 時間割を作ってある日は、時間割が前の配置のままになったことを覚えておく(WorkDay の先頭)
    work_day.update!(assignments: assignments, unassigned_staff_ids: unassigned, assignment_notes: notes,
                     standby_groups: standby.reject { |_, ids| ids.empty? },
                     schedule_outdated: work_day.schedule_outdated || ScheduleSlot.where(work_date: Current.work_date).exists?)
    # D(要注意)の人を重要な配置場所(を含むローテーション・その待機)に入れたら、止めずに知らせる(画面は読み直すので flash に入れる)
    add_caution_alert(caution_move_messages(moves))

    render json: { status: "success" }
  rescue => e
    Rails.logger.error("Rotation Update Error: #{e.message}")
    render json: { status: "error", message: e.message }, status: :internal_server_error
  end

  private

  # 勤務を分けた現場で、配置の画面の勤務のタブから押したとき(shift を付けて送る)は、その勤務だけを作り直す。
  # 出勤登録の画面から押したとき(shift なし)は、全部の勤務を作る(作り手の決め 2026-12-11)
  def daily_plan_builder
    if Current.site_shift && params[:shift].present?
      DailyPlanBuilder.new(policy: params[:policy], only_shift: Current.site_shift)
    else
      DailyPlanBuilder.new(policy: params[:policy])
    end
  end

  def not_attending_message(staff_ids)
    attending = Staff.attending_on(Current.work_date).where(id: staff_ids.compact).pluck(:id)
    return if (staff_ids.compact - attending).empty?

    whom = Current.site_shift ? "#{Current.site_shift.name}に出勤" : "#{helpers.work_day_word}に出勤"
    "#{whom}していない人は動かせません。出勤が変わったかもしれないので、画面を読み直してください。"
  end

  def short_after_standby_move(assignments, staff_id, target_staff_id, from_id, to_id)
    return if target_staff_id.present? && target_staff_id != staff_id
    return unless to_id == "unassigned" || to_id.blank? || to_id.start_with?("standby:")
    return unless (from_staff = assignments[from_id])&.include?(staff_id)

    post = Post.find_by(id: from_id)
    return unless post && from_staff.size <= post.required_count.to_i

    "「#{post.name}」は必要人数が#{post.required_count}人なので、休憩回しには移せません。" \
      "休憩回しの人の名札に重ねると、入れ替えられます。"
  end

  def pin_current_standby!(work_day, assignments, standby)
    forecast = RestForecast.new(Post.active_on(Current.work_date).includes(:post_activations),
                                Staff.attending_on(Current.work_date), assignments, standby:, date: Current.work_date)
    forecast.standby_cluster_ids.each do |staff_id, cluster|
      next unless work_day.unassigned_staff_ids.map(&:to_i).include?(staff_id)
      next if standby.values.flatten.include?(staff_id)

      (standby[cluster] ||= []) << staff_id
    end
  end

  # 配置場所の必要人数の合計と出勤者の数(DailyPlanBuilder.staff_shortage)
  # 勤務を分けた現場は、今の勤務の時間で数える
  def staff_shortage(posts, attending) = DailyPlanBuilder.staff_shortage(posts, attending, *Current.site_shift&.window)

  # 自動配置で、休憩の偏りを縮めるために待機へ回した人の知らせ(1行)
  def balanced_message(balanced)
    moves = balanced.map do |suggestion|
      "#{suggestion.staff.name}さんを「#{suggestion.to_label}」の#{suggestion.drop_to == "unassigned" ? "休憩回し" : "待機"}へ"
    end
    "休憩の偏りを縮めるため、#{moves.join('、')}回しました。"
  end

  # 「配置から時間割まで作る」ができたときの知らせ(notice と alert)
  # 作れたことは時間割の画面が出ることで分かるので、「作成しました」の知らせは出さない(画面の一番上に出て、
  # 表まで下へスクロールし直す手間になるため。作り手の声 2026-11-28)。自動で休憩の偏りを直した・作れなかった・
  # 人数が足りないなど、画面を見ても分からないことだけを知らせる
  def daily_plan_messages(result)
    return shift_plan_messages(result) if result.shift_results

    notice = balanced_message(result.balanced) if result.balanced.any?
    alerts = []
    if result.status == :partly_failed
      alerts << "一部のローテーションで時間割の作成に失敗しました: #{result.failed_groups.map(&:name).join("、")}"
    end
    alerts << shortage_message(result.shortage) if result.shortage
    { notice:, alert: alerts.join(" ").presence }.compact
  end

  # 勤務を分けた現場(DailyPlanBuilder の先頭)。勤務ごとに「早番: 〜」の形で知らせる
  def shift_plan_messages(result)
    notices = []
    alerts = []
    result.shift_results.each do |shift_result|
      name = shift_result.shift.name
      if shift_result.status == :missing
        alerts << "#{name}: 配置場所か出勤者が無いので、作っていません。"
        next
      end
      notices << "#{name}: #{balanced_message(shift_result.balanced)}" if shift_result.balanced.present?
      if shift_result.failed_groups.present?
        alerts << "#{name}: 一部のローテーションで時間割の作成に失敗しました: #{shift_result.failed_groups.map(&:name).join("、")}"
      end
      alerts << "#{name}: #{shortage_message(shift_result.shortage)}" if shift_result.shortage
    end
    { notice: notices.join(" ").presence, alert: alerts.join(" ").presence }.compact
  end

  def shortage_message(shortage)
    "出勤者が#{shortage[:short]}人足りません（必要 #{shortage[:required]}人 ／ 出勤 #{shortage[:attending]}人）。" \
      "人が入らない配置場所があります。"
  end
  helper_method :shortage_message

  # ［配置から時間割まで作る］を押して足りなかった現場・日付なら、まだ済んでいない手順(配置場所・出勤者)を赤く出す。
  # 両方そろったら覚えをやめる(作れたときも daily_plan でやめる)
  def missing_steps_to_highlight
    mark = session[:allocation_missing]
    return [] unless mark.is_a?(Hash) && mark["site_id"] == Current.site.id && mark["date"] == Current.work_date.iso8601

    steps = [ ("posts" if @posts.empty?), ("staffs" if @today_staffs.empty?) ].compact
    session.delete(:allocation_missing) if steps.empty?
    steps
  end

  # 自動配置に足りないものの知らせ(足りていれば nil)。
  # 1つも登録が無いのか、登録はあるがその日の分が選ばれていないのかで、やることが違うので言い分ける
  # result は DailyPlanBuilder の :missing の結果
  def missing_for_allocation(result)
    no_posts = result.missing.include?(:posts)
    no_staffs = result.missing.include?(:staffs)
    posts_registered = result.posts_registered
    staffs_registered = result.staffs_registered

    # 赤く光る手順カードで場所は分かるので、知らせは1行に収める
    day = helpers.work_day_word
    return "#{day}の配置場所と出勤者が選ばれていません（赤い手順）。" if no_posts && no_staffs && posts_registered && staffs_registered

    texts = []
    texts << (posts_registered ? "#{day}の配置場所が選ばれていません" : "配置場所がまだ登録されていません") if no_posts
    texts << (staffs_registered ? "#{day}の出勤者が選ばれていません" : "スタッフがまだ登録されていません") if no_staffs
    "#{texts.join("。")}（赤い手順）。"
  end

  def format_time(time_obj)
    return "" if time_obj.nil?
    if time_obj.respond_to?(:strftime)
      time_obj.strftime("%H:%M")
    else
      str = time_obj.to_s
      str.match?(/\A\d:\d{2}\z/) ? "0#{str}" : str
    end
  end
end
