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
      duration = ((Time.zone.parse(end_time) - Time.zone.parse(start_time)) / 60).round
      set << start_time if duration != base_duration_minutes
    end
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
end
