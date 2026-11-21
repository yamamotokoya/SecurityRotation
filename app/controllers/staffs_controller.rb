class StaffsController < ApplicationController
  before_action :set_staff, only: %i[ show edit update destroy ]
  before_action :require_photo_import_enabled, only: %i[ photo_extract photo_confirm photo_save ]

  # GET /staffs or /staffs.json
  # 出勤登録(毎日の画面)。1人1行のスイッチで出勤・休みを切り替え、終わったら［配置から時間割まで作る］。
  # 登録・編集は manage(スタッフの登録・編集)に分ける。人数が多くても1ページに全員を出す
  def index
    staffs = Staff.in_current_site.includes(:site_staffs).to_a
    @site_staff_count = staffs.size
    # 一覧の各行で出勤状況・評価を1人ずつ問い合わせないよう、まとめて読み込む
    @attending_ids = Staff.attending_on(Current.work_date).ids.to_set
    # 出勤を付け終わったら、この画面から［配置から時間割まで作る］を押せるようにする(ROADMAP 2-14)
    plan_posts = Post.for_rotation.active_on(Current.work_date).to_a
    @plan_posts_count = plan_posts.size
    # 必要人数は、その日の必要な配置場所の必要人数の合計(DailyPlanBuilder.staff_shortage と同じ数え方)
    @plan_required = plan_posts.sum { |post| post.required_count.to_i }
    # 出勤者が足りないときは、押す前の確認に自動配置の画面と同じ一文を出す
    @plan_shortage = DailyPlanBuilder.staff_shortage(plan_posts, @attending_ids.size)
    @plan_redo = Current.work_day.assignments.present? || ScheduleSlot.where(work_date: Current.work_date).exists?
    # 毎朝使うのは名前で探すことだけ。並び順は現場の既定のまま
    @filter = StaffListFilter.new(staffs, params.permit(:name))
    staffs = @filter.filtered
    @score_book = ScoreBook.new(staffs, Current.work_date)
    @staffs = StaffListOrder.new(staffs, key: Current.site.staff_sort, score_book: @score_book).sorted
  end

  # スタッフの登録・編集(最初に登録するとき・人が増えたときの画面)。出勤の切り替えは出さない
  def manage
    staffs = Staff.in_current_site.includes(:site_staffs, :qualifications).to_a
    # 会社の名簿にいて、この現場にはまだいない人(ほかの現場の応援隊員など)の人数
    @joinable_count = joinable_staffs.count
    @filter = StaffListFilter.new(staffs, params)
    @site_staff_count = staffs.size
    staffs = @filter.filtered
    @score_book = ScoreBook.new(staffs, Current.work_date)
    # 並び順は、選んだものがなければ現場の既定
    @order = StaffListOrder.new(staffs, key: params[:sort].presence || Current.site.staff_sort, score_book: @score_book)
    @staffs = @order.sorted
  end

  # 今の並び順を、この現場のスタッフ一覧の既定にする
  def default_sort
    if Current.site.update(staff_sort: params[:sort])
      redirect_to manage_staffs_path(sort: params[:sort]), notice: "スタッフ一覧の並び順の既定を「#{StaffListOrder::KEYS[params[:sort]]}」にしました。この現場を見る人みんなに効きます。"
    else
      redirect_to manage_staffs_path, alert: "並び順を選んでください。"
    end
  end

  # 評価の目安(この現場の設定)。次に評価を見るときから使う
  def grade_settings
    site = Current.site
    if site.update(params.expect(site: [ :grade_b_days, :grade_a_days, :grade_drop_gap_days ]))
      redirect_to manage_staffs_path(anchor: "grade-settings"),
        notice: "評価の目安を「B 出勤#{site.grade_b_days}日・A 出勤#{site.grade_a_days}日・" \
                "#{site.grade_drop_gap_days}日あいたら1段下げる」にしました。"
    else
      redirect_to manage_staffs_path(anchor: "grade-settings"), alert: site.errors.full_messages.join("。")
    end
  end

  # GET /staffs/1 or /staffs/1.json
  def show
  end

  # GET /staffs/new
  def new
    @staff = Staff.new
  end

  # GET /staffs/1/edit
  def edit
    load_ng_pairs
  end

  # POST /staffs or /staffs.json
  def create
    @staff = Staff.new(staff_params)
    return if handle_roster_match

    respond_to do |format|
      if @staff.save
        format.html { redirect_to manage_staffs_path, notice: "「#{@staff.name}」さんをスタッフに登録しました。" }
        format.json { render :show, status: :created, location: @staff }
      else
        format.html { render :new, status: :unprocessable_content }
        format.json { render json: @staff.errors, status: :unprocessable_content }
      end
    end
  end

  # PATCH/PUT /staffs/1 or /staffs/1.json
  def update
    respond_to do |format|
      if @staff.update(staff_params)
        format.html { redirect_to manage_staffs_path, notice: "「#{@staff.name}」さんの情報を更新しました。", status: :see_other }
        format.json { render :show, status: :ok, location: @staff }
      else
        format.html do
          load_ng_pairs
          render :edit, status: :unprocessable_content
        end
        format.json { render json: @staff.errors, status: :unprocessable_content }
      end
    end
  end

  # DELETE /staffs/1 or /staffs/1.json
  # この現場から外すだけで、会社の名簿には残す(名簿からの削除は会社の設定画面で管理者が行う)
  def destroy
    @staff.leave_current_site!

    respond_to do |format|
      format.html { redirect_to manage_staffs_path, notice: "「#{@staff.name}」さんをこの現場のスタッフ一覧から削除しました（会社の名簿には残っています）。", status: :see_other }
      format.json { head :no_content }
    end
  end

  # 会社の名簿にいる人を、この現場のスタッフに加える
  # 会社の名簿にいて、この現場にはまだいない人を、絞り込み・並べ替えて選ぶ画面
  def roster
    staffs = joinable_staffs.includes(:sites).to_a
    @roster_count = staffs.size
    @filter = StaffListFilter.new(staffs, params)
    @order = StaffListOrder.new(@filter.filtered, key: params[:sort], keys: StaffListOrder::ROSTER_KEYS)
    @staffs = @order.sorted
  end

  # 会社の名簿にいる人を、この現場に加える(何人かまとめて選べる)
  def join
    staffs = joinable_staffs.where(id: Array(params[:staff_ids]).push(params[:staff_id]).compact_blank).to_a
    if staffs.empty?
      redirect_back_or_to roster_staffs_path, alert: "加えるスタッフを選んでください。"
    else
      staffs.each(&:join_current_site!)
      names = staffs.map { |staff| "「#{staff.name}」さん" }
      redirect_to manage_staffs_path, notice: "#{names.first(3).join('、')}#{"ほか#{names.size - 3}名" if names.size > 3}をこの現場に加えました。"
    end
  end

  # 名簿の CSV を読み、貼り付けと同じ確認画面(列の割り当てつき)を出す。すぐには登録しない。
  # 読んだ表はタブ区切りの文字に直し、確認画面の隠し欄で持つ(読み直し・登録は貼り付けと同じ流れ)
  def import
    render_roster_confirm(StaffCsvReader.call(params[:file]), source: :csv)
  rescue StaffCsvReader::Error => e
    redirect_to manage_staffs_path, alert: e.message
  end

  # ★ 追加：名簿の写真をAIに読み取らせる
  # Turbo Driveはフォーム送信(POST)後に直接render(200)すると画面が更新されない
  # ため(何も起きていないように見える)、結果を一旦セッションへ保存してから
  # 確認画面(GET)へ必ずリダイレクトする。
  def photo_extract
    if params[:image].blank?
      return redirect_to manage_staffs_path, alert: "名簿の写真を選んでください。"
    end

    rows = StaffPhotoExtractor.new(params[:image]).call

    if rows.blank?
      return redirect_to manage_staffs_path, alert: "写真から名簿を読み取れませんでした。別の写真で試してください。"
    end

    session[:photo_extracted_rows] = rows
    redirect_to photo_confirm_staffs_path
  rescue StaffPhotoExtractor::UnsupportedImageError
    redirect_to manage_staffs_path, alert: "対応していない画像形式です。JPEG・PNG・WebPのいずれかで撮影しなおしてください。"
  rescue StandardError => e
    redirect_to manage_staffs_path, alert: "写真を読み取れませんでした: #{e.message}"
  end

  # ★ 追加：写真からの読み取り結果を確認・修正する画面
  def photo_confirm
    @rows = session[:photo_extracted_rows]

    if @rows.blank?
      return redirect_to manage_staffs_path, alert: "読み取り結果が見つかりませんでした。もう一度写真を読み取ってください。"
    end

    # 社員番号が誤読されていると「既存スタッフの更新」のつもりが別人として
    # 新規登録されてしまう恐れがあるため、既存スタッフと一致するかどうかを
    # あらかじめ突き合わせて確認画面に表示する
    @source = :photo
    load_roster_matches
    render :roster_confirm
  end

  # ★ 追加：確認画面で修正された内容をスタッフ台帳へ反映する
  def photo_save
    count, skipped = save_roster_rows(paste: false)

    session.delete(:photo_extracted_rows)
    flash[:alert] = attendance_skipped_message(skipped) if skipped > 0

    if count > 0
      # 保存できて、上限で出勤にしなかった人がいるときだけ、上限の案内を付ける
      flash[:plan_guide] = AttendanceLimit::PLAN_GUIDE if skipped > 0
      redirect_to manage_staffs_path, notice: "#{count}件の名簿を写真から取り込み、#{attend_param? ? '出勤履歴を更新しました！' : 'スタッフ一覧に入れました（出勤にはしていません）。'}"
    else
      redirect_to manage_staffs_path, alert: "取り込む行がありませんでした（チェックが外れているか、社員番号が空欄です）。"
    end
  rescue StandardError => e
    flash.delete(:plan_guide)
    redirect_to manage_staffs_path, alert: "保存できませんでした: #{e.message}"
  end

  # エクセルの名簿の列をコピーして貼り付けた文字を読み、確認画面を出す(AIは使わない)。
  # 写真と違い、読んだ行はセッション(クッキー)に入りきらないことがあるので、
  # フォームは Turbo を使わずに送ってもらい、確認画面をそのまま返す。
  # 確認画面の「列の割り当て」を直して「この割り当てで読み直す」を押すと、貼り付けた文字(隠し欄)と
  # 割り当て(columns[]・header)をつけてここへもう一度送られ、その割り当てで読み直す
  # CSV の確認画面からの読み直し(source=csv)もここに来る
  def paste_confirm
    render_roster_confirm(params[:roster_text].to_s, source: params[:source] == "csv" ? :csv : :paste)
  end

  # 貼り付けた名簿の確認画面から登録する。社員番号が空の行も、名前があれば新しい人として登録する
  def paste_save
    count, skipped, failures = save_roster_rows(paste: true)
    alerts = []
    alerts << "#{failures.size}人は登録できませんでした（#{failures.first(3).join('、')}#{' ほか' if failures.size > 3}）。" if failures.any?
    if skipped > 0
      alerts << attendance_skipped_message(skipped)
      flash[:plan_guide] = AttendanceLimit::PLAN_GUIDE
    end
    flash[:alert] = alerts.join(" ") if alerts.any?

    if count > 0
      notice =
        if attend_param? && skipped > 0
          # 上限で出勤にしなかった人がいるときは、全員が出勤になったと読めないように書く
          limit = AttendanceLimit.new
          plan = Current.organization.personal_paid? ? "個人プラン" : "無料プラン"
          "#{count}人を登録し、#{plan}なので#{limit.limit}人まで#{helpers.work_day_word}の出勤にしました。"
        else
          "#{count}人をスタッフに登録しました（#{attend_param? ? "#{helpers.work_day_word}の出勤にもしました" : '出勤にはしていません'}）。"
        end
      redirect_to manage_staffs_path, notice:
    elsif failures.any?
      redirect_to manage_staffs_path
    else
      redirect_to manage_staffs_path, alert: "登録する人がいませんでした（チェックが外れているか、名前が空欄です）。"
    end
  rescue StandardError => e
    redirect_to manage_staffs_path, alert: "登録できませんでした: #{e.message}"
  end

  # ★ 追加：本日の出勤/休み切り替えアクション
  # チェックを付けた人をまとめて出勤にする。休みに戻すのは1人ずつ(toggle_attendance)
  def attend
    attending_ids = Staff.attending_on(Current.work_date).select(:id)
    staffs = Staff.in_current_site.where(id: Array(params[:staff_ids]).compact_blank).where.not(id: attending_ids).to_a
    return redirect_back(fallback_location: staffs_path, alert: "出勤にする人を選んでください。") if staffs.empty?

    limit = AttendanceLimit.new
    unless limit.allows_adding?(staffs.size)
      left = [ limit.limit - limit.attending_count, 0 ].max
      return redirect_back fallback_location: staffs_path, alert: "#{staffs.size}人を選びましたが、あと#{left}人までしか出勤にできません。#{limit.message}",
                           flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    WorkHistory.transaction do
      staffs.each { |staff| staff.work_histories.create!(work_date: Current.work_date) }
    end

    names = staffs.map { |staff| "「#{staff.name}」さん" }
    flash[:notice] = "#{names.first(3).join('、')}#{"ほか#{names.size - 3}名" if names.size > 3}を#{helpers.work_day_word}の『出勤』にしました。"
    elsewhere = WorkHistory.unscoped.where(staff: staffs, work_date: Current.work_date).where.not(site_id: Current.site.id)
      .includes(:staff, :site).map { |work| "「#{work.staff.name}」さん（#{work.site.name}）" }
    flash[:alert] = "同じ日にほかの現場でも出勤になっている人がいます: #{elsewhere.join('、')}" if elsewhere.any?
    redirect_back fallback_location: staffs_path
  end

  def toggle_attendance
    @staff = Staff.in_current_site.find(params[:id])
    today_work = @staff.work_histories.find_by(work_date: Current.work_date)

    limit = AttendanceLimit.new
    if today_work.nil? && !limit.allows_adding?
      return redirect_back fallback_location: staffs_path, alert: limit.message, flash: { plan_guide: AttendanceLimit::PLAN_GUIDE }
    end

    if today_work
      today_work.destroy
      flash_msg = "「#{@staff.name}」さんを#{helpers.work_day_word}の『休み』に変更しました。"
    else
      @staff.work_histories.create!(work_date: Current.work_date)
      flash_msg = "「#{@staff.name}」さんを#{helpers.work_day_word}の『出勤』に変更しました！"
      other_sites = Site.where(id: WorkHistory.unscoped.where(staff: @staff, work_date: Current.work_date)
        .where.not(site_id: Current.site.id).select(:site_id)).pluck(:name)
      if other_sites.any?
        flash[:alert] = "「#{@staff.name}」さんは、同じ日に「#{other_sites.join('」「')}」にも出勤になっています。"
      end
    end

    # 元のページ（出勤登録の画面）に戻る
    redirect_back fallback_location: staffs_path, notice: flash_msg
  end

  private
    # 編集画面の「NGペア（この現場）」の欄
    def load_ng_pairs
      @ng_pairs = NgPair.involving(@staff).includes(:staff, :ng_staff)
      paired_ids = @ng_pairs.flat_map { |pair| [ pair.staff_id, pair.ng_staff_id ] }
      @ng_candidates = Staff.in_current_site.where.not(id: [ @staff.id, *paired_ids ]).order(:name)
    end

    # 会社の名簿にいて、この現場にはまだいない人
    def joinable_staffs = Staff.where.not(id: Staff.in_current_site.select(:id))

    # 名簿の確認画面(写真・貼り付け)で、各行が名簿の誰に当たるかを調べておく。
    # 社員番号が誤読・打ち間違いされていると「既存スタッフの更新」のつもりが別人として
    # 新しく登録されてしまうので、社員番号で見つかる人を出す。
    # 貼り付けでは、次の行は知らせて既定でチェックを外す(二重登録・別の人の上書きを防ぐ):
    # - 名前が無い・長すぎる行、区分が長すぎる行、名前が見出しの言葉(「氏名」など)の行(見出しの行を1人目として読んだかもしれない)
    # - 社員番号で見つかる人の名前が違う行(連番・年齢などの列を社員番号と取り違えたかもしれない)
    # - 貼り付けの中で同じ社員番号・同じ名前が2回目に出てきた行(同じ名前は社員番号が違っても)
    # - 社員番号が無く、同じ会社の名簿に同じ名前の人がいる行(同姓同名の別人なら、付け直せば新しく登録する)
    def load_roster_matches
      employee_numbers = @rows.filter_map { |row| row["employee_number"].presence }
      existing_staffs = Staff.where(employee_number: employee_numbers).index_by(&:employee_number)
      @existing_staff_names_by_employee_number = existing_staffs.transform_values(&:name)
      @row_statuses = @source == :photo ? photo_row_statuses : paste_row_statuses
      @row_changes = @source == :photo ? [] : paste_row_changes(existing_staffs)
    end

    # 貼り付けで既にいる人を更新する行の、変わる項目(「区分: アルバイト → 派遣」など)。
    # upsert_from_roster_row! と同じく、空の欄では変えないので出さない
    def paste_row_changes(existing_staffs)
      @rows.each_with_index.map do |row, i|
        staff = existing_staffs[row["employee_number"]]
        next [] unless @row_statuses[i] == :update && staff

        { "氏名" => [ staff.name, row["name"] ], "所属先" => [ staff.branch_name, row["branch_name"] ], "区分" => [ staff.staff_type, row["staff_type"] ] }
          .filter_map do |label, (before, after)|
            after = after.to_s.strip
            "#{label}: #{before.presence || '（なし）'} → #{after}" if after.present? && after != before.to_s
          end
      end
    end

    def photo_row_statuses
      @rows.map do |row|
        number = row["employee_number"].presence
        if number.nil? then :no_number
        elsif @existing_staff_names_by_employee_number[number] then :update
        else :new
        end
      end
    end

    def paste_row_statuses
      roster_names = Staff.pluck(:name).map { |name| name_key(name) }.to_set
      seen_names = Set.new
      seen_numbers = Set.new
      @rows.map do |row|
        number = row["employee_number"].presence
        key = name_key(row["name"])
        existing_name = number && @existing_staff_names_by_employee_number[number]
        status =
          if key.empty? then :no_name
          elsif StaffPasteParser::HEADER_ROLES.key?(StaffPasteParser.header_key(row["name"])) then :header_like
          elsif [ row["name"], row["branch_name"] ].any? { |value| value.to_s.length > StaffPasteParser::MAX_LENGTH } then :too_long
          elsif row["staff_type"].to_s.length > StaffPasteParser::MAX_TYPE_LENGTH then :type_too_long
          elsif number && seen_numbers.include?(number) then :same_number_in_paste
          elsif seen_names.include?(key) then :same_name_in_paste # 社員番号が違っても、同じ人を2回書いたことが多い
          elsif existing_name then name_key(existing_name) == key ? :update : :number_mismatch
          elsif number then :new
          elsif roster_names.include?(key) then :same_name
          else :new
          end
        seen_names << key unless key.empty?
        seen_numbers << number if number
        status
      end
    end

    def name_key(name) = name.to_s.gsub(/[[:space:]]/, "")

    # 貼り付け・CSV の文字(タブ区切り)を読み、確認画面を出す。列の割り当て(columns[]・header)があればそのとおりに読む
    def render_roster_confirm(text, source:)
      columns = params[:columns].is_a?(Array) ? params[:columns].map(&:to_s) : nil
      remap = columns.present?
      parser = StaffPasteParser.new(text, columns: columns, header: (params[:header] == "1" if remap), csv: source == :csv)
      verb = source == :csv ? "取り込んで" : "貼り付けて"
      if parser.too_long?
        return redirect_to manage_staffs_path, alert: "名簿が長すぎます。何回かに分けて#{verb}ください。"
      elsif parser.too_many?
        return redirect_to manage_staffs_path, alert: "一度に読めるのは#{StaffPasteParser::MAX_ROWS}人までです。何回かに分けて#{verb}ください。"
      elsif parser.blank? || (parser.empty? && !remap)
        empty_message =
          if source == :csv then "名簿のファイルから名前を読み取れませんでした。名前の列があるか、中身が空でないか確かめてください。"
          else "貼り付けた名簿から名前を読み取れませんでした。エクセルの名前の列を選んでコピーし、貼り付けてください。"
          end
        return redirect_to manage_staffs_path, alert: empty_message
      end

      @rows = parser.rows
      @paste_parser = parser
      @roster_text = text
      @source = source
      load_roster_matches
      render :roster_confirm
    end

    # 確認画面でチェックの付いた行を、スタッフ台帳に入れる。[登録した人数, 上限で出勤にできなかった人数, 登録できなかった行]
    # 貼り付け(paste: true)は社員番号が空の行も新しく登録する。ふりがなは貼り付けのときだけ使う(写真は今までどおり渡さない)。
    # 貼り付けは、長すぎるなどで登録できない行があっても、その行だけ飛ばしてほかの行は登録する(写真は今までどおり全部やめる)
    def save_roster_rows(paste:)
      rows = params.fetch(:rows, {}).values
      count = 0
      skipped = 0
      failures = []

      ActiveRecord::Base.transaction do
        rows.each do |row|
          next unless row[:include] == "1"

          staff = save_roster_row(row, paste:, failures:)
          count += 1 if staff
          skipped += 1 if staff&.attendance_skipped
        end
      end
      [ count, skipped, failures ]
    end

    # 1行分を登録する。貼り付けで登録できなかった行は failures に「名前: 理由」を足して nil を返す
    def save_roster_row(row, paste:, failures:)
      ActiveRecord::Base.transaction(requires_new: true) do
        Staff.upsert_from_roster_row!(
          employee_number: row[:employee_number],
          name: row[:name],
          branch_name: row[:branch_name],
          name_kana: (row[:name_kana].presence if paste),
          attend: attend_param?,
          without_number: paste,
          staff_type: (row[:staff_type].to_s.strip.presence if paste),
          default_staff_type: (params[:default_staff_type].to_s.strip.presence if paste)
        )
      end
    rescue ActiveRecord::RecordInvalid => e
      raise unless paste

      failures << "#{(row[:name].to_s.strip.presence || row[:employee_number]).to_s.truncate(20)}: #{e.record.errors.full_messages.first}"
      nil
    end

    # 確認画面の「この日の出勤にもする」。チェック欄が無い(古い画面から送られた)ときは出勤にする
    def attend_param? = params[:attend] != "0"

    def attendance_skipped_message(skipped)
      "#{skipped}人は名簿にだけ入れ、出勤にはしていません。#{AttendanceLimit.new.message}"
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_staff
      @staff = Staff.in_current_site.find(params.expect(:id))
    end

    # Only allow a list of trusted parameters through.
    # 社員番号が会社の名簿にすでにある人(ほかの現場で登録済みの人)を新規登録しようとしたとき。
    # 氏名も同じなら同じ人としてこの現場に加え、フォームの備考・評価をこの現場の分として保存する。
    # 氏名が違うときは打ち間違いかもしれないので加えず、名簿の人を見せて選んでもらう
    def handle_roster_match
      existing = @staff.employee_number.presence && Staff.find_by(employee_number: @staff.employee_number)
      return false unless existing

      if existing.in_current_site?
        @staff.errors.add(:base, "社員番号「#{existing.employee_number}」の「#{existing.name}」さんは、この現場にすでに登録されています。")
      elsif same_name?(existing.name, @staff.name)
        existing.join_current_site!
        site_params = staff_params.slice(:notes, :grade_override).compact_blank
        if site_params.blank? || existing.update(site_params)
          redirect_to manage_staffs_path, notice: "「#{existing.name}」さんはほかの現場で登録済みだったので、会社の名簿からこの現場に加えました。"
          return true
        end

        @staff.errors.add(:base, "「#{existing.name}」さんをこの現場に加えましたが、備考・評価は保存できませんでした（#{existing.errors.full_messages.join('、')}）。")
      else
        @roster_match = existing
        @staff.errors.add(:base, "社員番号「#{existing.employee_number}」は、会社の名簿ではすでに「#{existing.name}」さんです。")
      end

      render :new, status: :unprocessable_content
      true
    end

    def same_name?(a, b) = a.to_s.gsub(/[[:space:]]/, "") == b.to_s.gsub(/[[:space:]]/, "")

    def staff_params
      params.expect(staff: [ :employee_number, :name, :name_kana, :staff_type, :branch_name, :grade_override, :notes, qualification_ids: [] ])
    end

    # 名簿写真の AI 読み取りは今は止めている(StaffPhotoExtractor.enabled? を参照)
    def require_photo_import_enabled
      return if StaffPhotoExtractor.enabled?

      redirect_to manage_staffs_path, alert: "名簿の写真の読み取りは、今は使えません。CSV の取り込みか「＋ スタッフを登録」から登録してください。"
    end
end
