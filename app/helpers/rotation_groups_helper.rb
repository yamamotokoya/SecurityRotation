module RotationGroupsHelper
  # 🎨 循環グループ用の共通カラーパレット（メイン色 / 薄い背景色）
  COLOR_PALETTE = [
    { main: "#e03131", bg: "#fff5f5" }, # 赤グループ
    { main: "#1971c2", bg: "#e7f5ff" }, # 青グループ
    { main: "#2f9e44", bg: "#ebfbee" }, # 緑グループ
    { main: "#f59f00", bg: "#fff9db" }, # 黄グループ
    { main: "#9c36b5", bg: "#f8f0fc" }, # 紫グループ
    { main: "#d9480f", bg: "#fff4e6" }, # 橙グループ
    { main: "#0c8599", bg: "#e6fcff" }  # 水グループ
  ].freeze

  # 循環ローテに含まれない単独ポスト用（無色/薄グレー）
  DEFAULT_COLOR = { main: "#ced4da", bg: "#ffffff" }.freeze

  # 循環グループID/コード（重複なしの一覧）を抽出
  def extract_group_ids(posts)
    posts.map { |p| group_key_for(p) }.compact.uniq
  end

  # ポストがその日に回る循環グループのキー(グループ名)。単独で使う日は nil
  def group_key_for(post)
    return nil unless post.respond_to?(:cycle_code_on)

    post.cycle_code_on(Current.work_date)
  end

  # ポストに対応するカラー設定を取得（同一 rotation_group_code ＝ 同じ色）
  def color_config_for_post(post, group_ids)
    key = group_key_for(post)
    return DEFAULT_COLOR if key.nil?

    group_index = group_ids.index(key) || 0
    COLOR_PALETTE[group_index % COLOR_PALETTE.size]
  end

  # グループコード自体からカラー設定を取得（配置場所一覧で、候補グループ
  # ごとにポストをまとめて表示する際に使う）
  def color_config_for_group_code(group_code, group_ids)
    return DEFAULT_COLOR if group_code.nil?

    group_index = group_ids.index(group_code) || 0
    COLOR_PALETTE[group_index % COLOR_PALETTE.size]
  end

  # 表示用のグループ名（rotation_group_code の値）を取得
  def group_name_for_post(post)
    group_key_for(post)
  end

  # エラー防止のための後方互換用メソッド
  def group_number_for_post(post, group_ids = [])
    key = group_key_for(post)
    return nil if key.nil?

    (group_ids.index(key) || 0) + 1
  end

  # 🕒 基本の交代時間（分）と異なるコマ（例外ルール適用中）の開始時刻一覧を返す
  # time_slots: [["08:00", "08:30"], ...] の配列
  def custom_duration_starts(time_slots, base_duration_minutes)
    (time_slots || []).each_with_object(Set.new) do |(start_time, end_time), set|
      set << start_time if slot_length_minutes(start_time, end_time) != base_duration_minutes
    end
  end

  # コマの長さ(分)。"HH:MM" どうしで、夜中の0時をまたぐコマ(23:30〜翌00:30)も数える
  def slot_length_minutes(start_time, end_time)
    length = (ShiftClock.minutes(end_time) - ShiftClock.minutes(start_time)) % ShiftClock::DAY_MINUTES
    length.zero? ? ShiftClock::DAY_MINUTES : length
  end

  # 時間割（スタッフ列表示）用の色。見出しの背景と、待機/休憩のコマの塗り分けに使う。
  # 明るさも変えて、色の見分けが苦手な人にも区別できるようにする
  STAFF_COLUMN_COLORS = [
    { bg: "#DCE5F5", text: "#24365F" }, # 青
    { bg: "#FCE3C8", text: "#8F420A" }, # 橙
    { bg: "#D7EFE3", text: "#1F6E49" }, # 緑
    { bg: "#E7DFF2", text: "#4B2E6B" }, # 紫
    { bg: "#F7D9DE", text: "#7A2335" }, # 桃
    { bg: "#D3EAF0", text: "#155763" }, # 水
    { bg: "#F2E9C2", text: "#5E4A0B" }, # 黄
    { bg: "#BFCCE6", text: "#14213D" }  # 濃い青
].freeze

  # スタッフの列インデックスに応じた配色を返す（8色を超えたら循環する）
  def staff_column_color(index)
    STAFF_COLUMN_COLORS[index % STAFF_COLUMN_COLORS.size]
  end

  # 場所ごとの表(_matrix)の列。横 = 配置場所、縦 = 時刻、マス = その時間にそこへ入る人。
  #   key       … ドラッグの欄の名前(data-drag-id)。配置場所は ID、休憩は "standby:rest"、待機は "standby:standby"
  #   kind      … :duty / :rest / :standby
  #   watch_gap … 人が足りない時間に「空き」を出すか。その日にこの班で回している配置場所だけ
  #               (例外配置で1コマだけ入った、ほかの班・例外専用の配置場所には出さない)
  PlaceColumn = Data.define(:key, :label, :post, :kind, :watch_gap) do
    def off? = kind != :duty
  end

  # 並び: その班の配置場所を登録した順(自動配置の画面と同じ) → 例外配置で入ったほかの配置場所を登録した順 →
  # 右端に「休憩」「待機」(その日に休憩・待機の人がいるときだけ)。
  # 班の配置場所でも、その日に必要でない場所・その日だけ単独交代で使う場所(Post#solo_on?。単独交代の班の表に出る)は、
  # この班のコマが無ければ出さない
  def place_matrix_columns(rotation_group, posts, schedule_slots, date)
    used_post_ids = schedule_slots.filter_map { |s| s.post_id if s.duty? }.to_set
    active_post_ids = Post.active_on(date).where(id: posts.map(&:id)).ids.to_set
    group_post_ids = rotation_group.post_ids.to_set
    run_here = posts.select do |p|
      group_post_ids.include?(p.id) && active_post_ids.include?(p.id) && !(rotation_group.multi_post? && p.solo_on?(date))
    end.map(&:id).to_set

    columns = posts.select { |p| used_post_ids.include?(p.id) || run_here.include?(p.id) }
                   .sort_by { |p| [ group_post_ids.include?(p.id) ? 0 : 1, p.id ] }
                   .map { |p| PlaceColumn.new(key: p.id.to_s, label: p.name, post: p, kind: :duty, watch_gap: run_here.include?(p.id)) }
    columns << PlaceColumn.new(key: "standby:rest", label: "休憩", post: nil, kind: :rest, watch_gap: false) if schedule_slots.any?(&:rest?)
    if schedule_slots.any? { |s| place_matrix_column_key(s) == "standby:standby" }
      columns << PlaceColumn.new(key: "standby:standby", label: "待機", post: nil, kind: :standby, watch_gap: false)
    end
    columns
  end

  # コマがどの列に入るか(配置場所の無い勤務のコマは待機の列に出す)
  def place_matrix_column_key(slot)
    return "standby:rest" if slot.rest?
    return slot.post_id.to_s if slot.duty? && slot.post_id

    "standby:standby"
  end

  # 班ごとの知らせ(休憩の無い人・夜勤明けの重なり・資格者の不足・経験者がいるか)。場所ごとの表の班の見出しと、
  # 人ごとの表の上の「班ごとの知らせ」の両方に出す。[文, CSS のクラス] の並び。
  # 班の ID でためておき、場所ごとの表と人ごとの表で二度作らない。
  # shown_group_ids: 人ごとの表のように、いくつかの班の知らせを並べるときの班。ほかの班の配置場所の資格の知らせは、
  # その配置場所の班も並んでいれば、そちらにだけ出す(同じ知らせを2回並べない)
  def group_caution_messages(board, rest_summary, shown_group_ids: nil)
    group = board[:rotation_group]
    schedule_slots = board[:schedule_slots]
    @group_cautions ||= {}
    base, qualification, experience = @group_cautions[group.id] ||= begin
      messages = []

      # 休憩の無い人を知らせる。固定配置は交代しないので、休憩は「例外配置」で手動で入れてもらう
      no_rest = schedule_slots.any? && rest_summary ? rest_summary.resting_none_in(group) : []
      if no_rest.any? && group.fixed?
        messages << [ "交代なしの配置のため休憩が入っていません（#{no_rest.map(&:name).join("、")}）。［直す］を押し、名札の「✎」から「休憩にする」を選んで休憩を入れてください。", "rest-warning" ]
      elsif no_rest.any?
        messages << [ "この班は交代がありません。休憩0分の人がいます（#{no_rest.map(&:name).join("、")}）。", "rest-warning" ]
      end

      # 前の日・次の日の時間割と同じ人の時間が重なる(夜勤明けなど)。作るのは止めずに知らせる(CrossDayOverlap)
      messages.concat(Array(board[:cross_day_warnings]).map { |message| [ message, "rest-warning" ] })

      date = schedule_slots.first&.work_date
      [ messages, date ? qualification_shortage_entries(group, date) : [], date ? experience_shortage_entries(group, date) : [] ]
    end

    if shown_group_ids
      shown = shown_group_ids.to_set
      foreign = ->(entry) { !entry.own && entry.owner_ids.any? { |id| shown.include?(id) } }
      qualification = qualification.reject(&foreign)
      experience = experience.reject(&foreign)
    end
    # 資格者が休憩・待機中のための知らせは、班長の決めどおりの状態なので、本当の不足より弱い見た目にする。
    # 経験者の知らせ(ExperienceShortageBook)も、交代で毎日のように出るので、同じく弱い見た目にする
    base + qualification.map { |entry| [ entry.text, entry.resting ? "qual-status qual-status-resting" : "qual-status qual-status-short" ] } +
      experience.map { |entry| [ entry.text, "qual-status qual-status-resting" ] }
  end

  # 経験者がいるかの知らせ(文の配列)。条件は ExperienceShortageBook の先頭
  def experience_shortages_for(group, date = Current.work_date)
    experience_shortage_entries(group, date).map(&:text)
  end

  # その日の経験者の知らせの帳面も、日付ごとに1回だけ作る
  def experience_shortage_entries(group, date)
    @experience_shortage_books ||= {}
    (@experience_shortage_books[date] ||= ExperienceShortageBook.new(date)).entries_for(group.id)
  end

  # 資格が要る配置場所に資格者がいない時間の知らせ(文の配列)。数え方は QualificationShortageBook の先頭
  def qualification_shortages_for(group, date = Current.work_date)
    qualification_shortage_entries(group, date).map(&:text)
  end

  # その日の資格の知らせの帳面は、日付ごとに1回だけ作る(班がいくつあっても読み込みは増えない)
  def qualification_shortage_entries(group, date)
    @qualification_shortage_books ||= {}
    (@qualification_shortage_books[date] ||= QualificationShortageBook.new(date)).entries_for(group.id)
  end

  # 班の回り方の札。「配置場所は固定」の班だけに出す(班の一覧・時間割・自動配置の見出し)
  def rotation_style_pill(group)
    return unless group&.multi_post? && group.stay?

    tag.span("配置場所は固定", class: "pill pill-stay", title: "持ち場の人は動かず、休憩回しの人が順に入ります")
  end

  # 「配置場所は固定」の班の休憩回しの人(その日の時間割を作ったときの記録から)
  def stay_reliever_ids_for(group, date)
    Array(SharedReliefScheduler.stay_record_for(group, date)&.dig("reliever_ids")).map(&:to_i).to_set
  end

  # 全体の休憩回しの人(その日の記録 WorkDay#shared_relief の reliever_ids)。班をまたいで休憩回しを共有する日
  # (Site#shared_relief)に、全部の班を回る人。現場の班長の考え方で、この人たちはどの班にも属さない:
  # 班の表の「この班の人」には出さず、班の表とは別に「全体の休憩回し」として出す(shared_relievers の部分・人ごとの表)。
  # 班の中の休憩回し(「配置場所は固定」の班の stay_reliever_ids_for)は、その班に属すとみなして班に出す。
  # 共有しない日は空
  def shared_reliever_ids_on(site_id, date)
    @shared_reliever_ids ||= {}
    @shared_reliever_ids[[ site_id, date ]] ||= begin
      record = SharedReliefScheduler.saved(site_id, date)
      record["group_ids"].present? ? Array(record["reliever_ids"]).map(&:to_i).to_set : Set.new
    end
  end

  # 全体の休憩回しの人の1日の流れ。続く同じ班・同じ配置場所・同じ休憩はまとめる。
  # 戻り値: [[開始の分, 終了の分, コマ], ...](勤務日の0時からの分)
  def shared_relief_flow(slots)
    slots.sort_by(&:start_minute).each_with_object([]) do |slot, flow|
      last = flow.last
      if last && last[1] == slot.start_minute && [ last[2].rotation_group_id, last[2].post_id, last[2].slot_type ] == [ slot.rotation_group_id, slot.post_id, slot.slot_type ]
        last[1] = slot.end_minute
      else
        flow << [ slot.start_minute, slot.end_minute, slot ]
      end
    end
  end

  # 「ローテーション順」のボタンを出すか。「配置場所は固定」の班は持ち場の人が回らず、休憩回しの人が
  # 入る順も休憩の少ない人・入った回数で決まる(ローテーション順は使わない)ので出さない
  def show_sequence_button?(group) = !group.stays_put?

  # 自動配置画面は班を名前で並べるので、「配置場所は固定」の班の名前をまとめて引く
  def stay_rotation_group_names(names)
    RotationGroup.where(name: names, rotation_type: :multi_post, rotation_style: :stay).pluck(:name).to_set
  end

  # 班の回り方を選ぶカードの小さな図。配置場所の箱が3つ並ぶ。
  #   :rotate … 人が矢印で箱を順に回る
  #   :stay   … 人は箱に留まり、休憩回しの人(白抜き)から各箱へ点線の矢印が伸びる
  # 意味は横の文章で伝えるので、読み上げでは飛ばす(aria-hidden)
  def rotation_style_diagram(style)
    marker = "rs-arrow-#{style}"
    boxes = [ 8, 88, 168 ].zip(%w[A B C]).map do |x, name|
      %(<rect class="rs-box" x="#{x}" y="24" width="64" height="48" rx="6"/>) +
        %(<text class="rs-label" x="#{x + 7}" y="37">#{name}</text>)
    end.join
    people = [ 40, 120, 200 ].map { |cx| rotation_style_person(cx, 52) }.join

    arrows =
      if style.to_sym == :stay
        # 休憩回しの人(下の真ん中)から、A・B・C のそれぞれへ点線の矢印を伸ばす(休む人の場所へ入る)
        # 班をまたぐ休憩回しの図と同じ形: 点線の弧のあと短い実線、線は三角の底辺の真ん中に届く
        [ [ 106, 110, 40 ], [ 120, 104, 120 ], [ 134, 110, 200 ] ].map do |sx, sy, ex|
          %(<path class="rs-arrow rs-arrow-dashed" d="M#{sx} #{sy} Q#{ex} #{sy} #{ex} 92"/>) +
            %(<path class="rs-arrow" d="M#{ex} 92 L#{ex} 86" marker-end="url(##{marker})"/>)
        end.join +
          rotation_style_person(120, 118, relief: true) +
          %(<text class="rs-caption" x="120" y="146" text-anchor="middle">休憩回し</text>) +
          %(<text class="rs-note" x="120" y="14" text-anchor="middle">持ち場の人は動かない</text>)
      else
        %(<path class="rs-arrow" d="M48 19 Q80 2 112 19" marker-end="url(##{marker})"/>) +
          %(<path class="rs-arrow" d="M128 19 Q160 2 192 19" marker-end="url(##{marker})"/>) +
          %(<path class="rs-arrow" d="M196 78 Q120 104 44 78" marker-end="url(##{marker})"/>) +
          %(<text class="rs-note" x="120" y="118" text-anchor="middle">全員が順に回る</text>)
      end

    <<~SVG.html_safe
      <svg class="rotation-style-diagram" viewBox="0 0 240 #{style.to_sym == :stay ? 150 : 126}" aria-hidden="true" focusable="false">
        <defs>
          <marker id="#{marker}" viewBox="0 0 10 10" refX="#{style.to_sym == :stay ? 0 : 8}" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
            <path class="rs-arrow-head" d="M0 0 L10 5 L0 10 z"/>
          </marker>
        </defs>
        #{boxes}#{people}#{arrows}
      </svg>
    SVG
  end

  # 班をまたぐ休憩回しを選ぶカードの小さな図。班が2つ(配置場所2つずつ)並ぶ。
  #   :own   … 休憩回しの人が班ごとに班の枠の中にいて、自分の班の配置場所にだけ入る
  #   :cross … 休憩回しの人が、2つの班の配置場所のどれにも入る
  # 意味は横の文章で伝えるので、読み上げでは飛ばす(aria-hidden)
  def relief_mode_diagram(mode)
    marker = "rm-arrow-#{mode}"
    # (sx, sy) から箱 ex の下へ。点線の弧のあと、短い実線の先に三角を付け、線が三角の底辺の真ん中に届くようにする
    arrow = lambda do |sx, sy, ex|
      %(<path class="rs-arrow rs-arrow-dashed" d="M#{sx} #{sy} Q#{ex} #{sy} #{ex} 90"/>) +
        %(<path class="rs-arrow" d="M#{ex} 90 L#{ex} 84" marker-end="url(##{marker})"/>)
    end
    # 自分の班の中だけのときは、休憩回しの人も班の枠の中に入れる(班の外へ出ないことを見せる)
    frame_height = mode.to_sym == :cross ? 60 : 140
    groups = [ [ 4, "班1", %w[A B] ], [ 124, "班2", %w[C D] ] ].map do |gx, gname, names|
      %(<rect class="rs-group" x="#{gx}" y="18" width="112" height="#{frame_height}" rx="8"/>) +
        %(<text class="rs-note" x="#{gx + 56}" y="13" text-anchor="middle">#{gname}</text>) +
        names.each_with_index.map do |name, i|
          x = gx + 6 + i * 52
          %(<rect class="rs-box" x="#{x}" y="26" width="48" height="44" rx="6"/>) +
            %(<text class="rs-label" x="#{x + 5}" y="38">#{name}</text>) +
            rotation_style_person(x + 28, 52)
        end.join
    end.join

    relief =
      if mode.to_sym == :cross
        # 休憩回しの人の肩から、4つの箱の下の真ん中へ弧で伸ばす。先の三角は真上を向けて箱に入るように見せる
        arrow.(108, 110, 34) + arrow.(112, 102, 86) + arrow.(128, 102, 154) + arrow.(132, 110, 206) +
          rotation_style_person(120, 116, relief: true) +
          %(<text class="rs-caption" x="120" y="146" text-anchor="middle">休憩回し</text>)
      else
        [ 60, 180 ].map do |cx|
          arrow.(cx - 10, 110, cx - 26) + arrow.(cx + 10, 110, cx + 26) +
            rotation_style_person(cx, 116, relief: true) +
            %(<text class="rs-caption" x="#{cx}" y="146" text-anchor="middle">休憩回し</text>)
        end.join
      end

    <<~SVG.html_safe
      <svg class="rotation-style-diagram relief-mode-diagram" viewBox="0 0 240 #{mode.to_sym == :cross ? 152 : 162}" aria-hidden="true" focusable="false">
        <defs>
          <marker id="#{marker}" viewBox="0 0 10 10" refX="0" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
            <path class="rs-arrow-head" d="M0 0 L10 5 L0 10 z"/>
          </marker>
        </defs>
        #{groups}#{relief}
      </svg>
    SVG
  end

  private

  # 図の中の人(頭と肩)。休憩回しの人は白抜きにして見分ける
  def rotation_style_person(cx, cy, relief: false)
    klass = relief ? "rs-person rs-person-relief" : "rs-person"
    %(<g class="#{klass}"><circle cx="#{cx}" cy="#{cy - 7}" r="5"/>) +
      %(<path d="M#{cx - 9} #{cy + 11} a9 9 0 0 1 18 0 z"/></g>)
  end
end
