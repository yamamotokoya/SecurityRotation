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

  # ポストが属する循環グループのキーを取得（`rotation_group_code` を参照）
  def group_key_for(post)
    return nil if post.nil?

    if post.respond_to?(:rotation_group_code) && post.rotation_group_code.present?
      return post.rotation_group_code
    end

    nil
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

  # ★ 追加: 配置場所一覧の表示用。あるポストが「本日使用中」のグループだけ
  # でなく、候補登録(PostRotationOption)している循環グループも含めた
  # 所属先コード一覧を返す。候補はあるが現在未選択のグループの一覧にも
  # 表示されるようにすることで、「候補に入れたはずなのに一覧から消えて
  # いて、未登録だと勘違いする」事故を防ぐ。
  def candidate_group_codes_for(post)
    codes = post.post_rotation_options.select { |o| o.rotation_type == "multi_post" }.map(&:group_code)
    codes << post.rotation_group_code if post.rotation_type == "multi_post"
    codes.compact.uniq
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
      duration = ((Time.zone.parse(end_time) - Time.zone.parse(start_time)) / 60).round
      set << start_time if duration != base_duration_minutes
    end
  end

  # 🎨 時間割マトリクス（スタッフ列表示）用のカラーパレット。
  # ヘッダーの背景色と、待機/休憩セルの塗り分けに使う。
  STAFF_COLUMN_COLORS = [
    { bg: "#4dabf7", text: "#0b1f33" }, # 青
    { bg: "#212529", text: "#ffffff" }, # 黒
    { bg: "#69db7c", text: "#0b2e17" }, # 緑
    { bg: "#e64980", text: "#ffffff" }, # ピンク
    { bg: "#ffd43b", text: "#3a2e00" }, # 黄
    { bg: "#63e6be", text: "#04352a" }, # ティール
    { bg: "#ff922b", text: "#3a1c00" }, # オレンジ
    { bg: "#fa5252", text: "#ffffff" }  # 赤
  ].freeze

  # スタッフの列インデックスに応じた配色を返す（8色を超えたら循環する）
  def staff_column_color(index)
    STAFF_COLUMN_COLORS[index % STAFF_COLUMN_COLORS.size]
  end
end