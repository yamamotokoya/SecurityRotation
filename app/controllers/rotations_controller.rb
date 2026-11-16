class RotationsController < ApplicationController

  def show
    # 班が1つも無い場合は、最初の班を作成
    @rotation_group = RotationGroup.first_or_create!(
      name: "本日の班",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30
    )

    # 登録した順(時間割の画面・共有画面の表もこの順にそろえる。RotationDisplayOrder)
    @posts = Post.for_rotation.active_on(Current.work_date).includes(:post_activations).order(:id)

    # 本日「出勤」登録されているスタッフのみを対象にする（未登録なら対象0人）
    @today_staffs = Staff.attending_on(Current.work_date)

    # ★ 追加: STEP1「本日必要な配置場所」・STEP2「出勤スタッフ」の完了状況を
    # この画面にカードで表示するための母数。実際の登録・切り替え作業は
    # 配置場所一覧・スタッフ一覧の各ページで行い、終わったらこの画面に戻る。
    @total_posts_for_rotation = Post.for_rotation.count
    @total_staffs = Staff.in_current_site.count

    @work_day = Current.work_day
    @assignments = @work_day.assignments
    @assignment_notes = @work_day.assignment_notes

    # ★ 追加: ポストカード・待機エリアで使うスタッフと評価をまとめて読み込む
    # (ポストごと・人ごとにSQLを発行しないため)
    shown_staff_ids = @assignments.values.flatten.map(&:to_i) + @work_day.unassigned_staff_ids.map(&:to_i)
    @staffs_by_id = Staff.where(id: shown_staff_ids).index_by(&:id)
    @score_book = ScoreBook.new(@staffs_by_id.values, Current.work_date)
    @qualification_book = QualificationBook.new(@staffs_by_id.values)
    @requirements_by_post = QualificationBook.requirements_by_post(@posts.map(&:id))
    # 時間割を作る前に、班ごとの休憩の見込みと、偏りを縮める提案を出す
    if @assignments.present?
      @rest_forecast = RestForecast.new(@posts, @today_staffs, @assignments, standby: @work_day.standby_groups, date: Current.work_date,
                                                                             unassigned: @work_day.unassigned_staff_ids)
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

  def create
    limit = AttendanceLimit.new
    if limit.exceeded?
      return redirect_to rotation_path, alert: limit.exceeded_message("実行"), flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    # 何度押しても同じ結果になるよう、登録の順(ID)で渡す(StaffAllocator・RestForecast.balance とも)
    staffs = Staff.attending_on(Current.work_date).order(:id).to_a
    posts = Post.for_rotation.active_on(Current.work_date).order(:id).to_a

    # 配置場所か出勤の人(または両方)が無いまま押されたら、配置せずに何が足りないかを知らせる
    if (missing = missing_for_allocation(posts, staffs))
      # 足りない手順(配置場所を選ぶ・出勤者を選ぶ)のカードを赤く光らせるために、どれが足りないかも渡す
      # 手順を1つ済ませて戻ってきても、まだ済んでいない手順は赤いままにする(現場・日付ごとに覚えておく)
      session[:allocation_missing] = { "site_id" => Current.site.id, "date" => Current.work_date.iso8601 }
      return redirect_to rotation_path, alert: missing
    end

    policy = StaffAllocator.normalize_policy(params[:policy])

    # ★ 修正: 割り当て処理は StaffAllocator に移し、選んだ理由も記録する
    result = StaffAllocator.new(posts:, staffs:, policy:, date: Current.work_date).call

    # 休憩の偏りを縮める提案(RestForecast#suggestion)が出なくなるまで、その移し方を当てはめておく
    # (自動配置の直後には提案が出ない。手動で動かして偏ったときだけ提案が出る)
    # 自動配置をやり直したら、待機の人を手で班に決めた分も白紙に戻す
    assignments, unassigned_ids, standby, balanced, filled = RestForecast.balance(posts, staffs, result.assignments,
                                                                                  unassigned: result.unassigned.map(&:id), date: Current.work_date)
    notes = result.notes.deep_dup
    balanced.each { |suggestion| notes.each_value { |n| n["reasons"]&.delete(suggestion.staff.id.to_s) } }
    # 待機へ回した人の代わりに、同じ班の待機から配置場所へ入れた人
    filled.each do |post_id, staff_id|
      (notes[post_id] ||= { "reasons" => {}, "warnings" => [] })["reasons"] ||= {}
      notes[post_id]["reasons"][staff_id.to_s] = [ "休憩の偏りを縮めるため、待機から入れました" ]
    end

    # ★ 修正: 割り当て結果はセッションではなく、編集中の日付の WorkDay に保存する
    Current.work_day.update!(assignments:, unassigned_staff_ids: unassigned_ids,
                             policy: policy, assignment_notes: notes, standby_groups: standby)

    session.delete(:allocation_missing)
    notice = "「#{StaffAllocator::POLICIES[policy]}」の方針で自動配置しました。"
    notice += balanced_message(balanced) if balanced.any?
    # 自動配置はするが、必要人数の合計に出勤者が足りないときは警告も出す
    if (shortage = staff_shortage(posts, staffs.size))
      redirect_to rotation_path, notice: notice, alert: shortage_message(shortage)
    else
      redirect_to rotation_path, notice: notice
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

    work_day.update!(assignments: assignments, unassigned_staff_ids: unassigned, assignment_notes: notes,
                     standby_groups: standby.reject { |_, ids| ids.empty? })

    render json: { status: "success" }
  rescue => e
    Rails.logger.error("Rotation Update Error: #{e.message}")
    render json: { status: "error", message: e.message }, status: :internal_server_error
  end

  private

  def pin_current_standby!(work_day, assignments, standby)
    forecast = RestForecast.new(Post.for_rotation.active_on(Current.work_date).includes(:post_activations),
                                Staff.attending_on(Current.work_date), assignments, standby:, date: Current.work_date)
    forecast.standby_cluster_ids.each do |staff_id, cluster|
      next unless work_day.unassigned_staff_ids.map(&:to_i).include?(staff_id)
      next if standby.values.flatten.include?(staff_id)

      (standby[cluster] ||= []) << staff_id
    end
  end

  # 配置場所の必要人数の合計と出勤者の数。出勤者が少なければ { required:, attending:, short: } を返す(足りていれば nil)
  def staff_shortage(posts, attending)
    required = posts.sum { |post| post.required_count.to_i }
    return nil if posts.empty? || attending.zero? || attending >= required

    { required:, attending:, short: required - attending }
  end

  # 自動配置で、休憩の偏りを縮めるために待機へ回した人の知らせ(1行)
  def balanced_message(balanced)
    moves = balanced.map do |suggestion|
      "#{suggestion.staff.name}さんを「#{suggestion.to_label}」の#{suggestion.drop_to == "unassigned" ? "休憩回し" : "待機"}へ"
    end
    "休憩の偏りを縮めるため、#{moves.join('、')}回しました。"
  end

  def shortage_message(shortage)
    "出勤者が#{shortage[:short]}人足りません（必要 #{shortage[:required]}人 ／ 出勤 #{shortage[:attending]}人）。" \
      "人が入らない配置場所があります。"
  end
  helper_method :shortage_message

  # 自動配置を押して足りなかった現場・日付なら、まだ済んでいない手順(配置場所・出勤者)を赤く出す。
  # 両方そろったら覚えをやめる(自動配置ができたときも create でやめる)
  def missing_steps_to_highlight
    mark = session[:allocation_missing]
    return [] unless mark.is_a?(Hash) && mark["site_id"] == Current.site.id && mark["date"] == Current.work_date.iso8601

    steps = [ ("posts" if @posts.empty?), ("staffs" if @today_staffs.empty?) ].compact
    session.delete(:allocation_missing) if steps.empty?
    steps
  end

  # 自動配置に足りないものの知らせ(足りていれば nil)。
  # 1つも登録が無いのか、登録はあるがその日の分が選ばれていないのかで、やることが違うので言い分ける
  def missing_for_allocation(posts, staffs)
    return nil if posts.any? && staffs.any?

    # 赤く光る手順カードで場所は分かるので、知らせは1行に収める
    day = helpers.work_day_word
    posts_registered = Post.for_rotation.exists?
    staffs_registered = Staff.in_current_site.exists?
    return "#{day}の配置場所と出勤者が選ばれていません（赤い手順）。" if posts.empty? && staffs.empty? && posts_registered && staffs_registered

    texts = []
    texts << (posts_registered ? "#{day}の配置場所が選ばれていません" : "配置場所がまだ登録されていません") if posts.empty?
    texts << (staffs_registered ? "#{day}の出勤者が選ばれていません" : "スタッフがまだ登録されていません") if staffs.empty?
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
