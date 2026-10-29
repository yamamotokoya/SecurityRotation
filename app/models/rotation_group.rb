class RotationGroup < ApplicationRecord
  enum :rotation_type, { single_post: 0, multi_post: 1, fixed: 2 }

  def rotation_type_text
    case rotation_type
    when "single_post" then "単独配置"
    when "multi_post"  then "循環ローテーション"
    when "fixed"       then "固定配置"
    else rotation_type
    end
  end

  has_many :rotation_group_posts, dependent: :destroy
  has_many :posts, through: :rotation_group_posts

  has_many :rotation_group_staffs, dependent: :destroy
  has_many :staffs, through: :rotation_group_staffs

  has_many :schedule_slots, dependent: :destroy

  has_many :rotation_group_time_rules, dependent: :destroy
  accepts_nested_attributes_for :rotation_group_time_rules, allow_destroy: true, reject_if: :all_blank

  has_many :schedule_overrides, dependent: :destroy

  validates :name, presence: true
  validates :slot_duration_minutes, presence: true, numericality: { greater_than: 0 }

  # ★ 追加: 終業時刻が始業時刻以前(夜勤などで日をまたぐ、または同時刻)の
  # 設定かどうか。RotationScheduleGenerator#calculate_time_slots は始業・
  # 終業を同じ日付の時刻として比較しているため、この設定だとコマが0件に
  # なり時間割が空になる。日またぎの本対応までは、保存時に警告を出すために使う。
  def crosses_midnight?
    return false if start_time.nil? || end_time.nil?

    end_time.strftime("%H:%M") <= start_time.strftime("%H:%M")
  end

  # ★ 追加: 循環の並び順（「ポストA→ポストB→休憩→ポストC」のように、
  # 休憩を好きな位置に挟んだ巡回順を指定したい場合に使う）。
  # rotation_sequence列にJSON配列で
  #   [{"type":"post","post_id":1},{"type":"rest"},{"type":"post","post_id":2}]
  # のように保存する。
  def sequence_items
    return [] if rotation_sequence.blank?

    JSON.parse(rotation_sequence)
  rescue JSON::ParserError
    []
  end

  def sequence_items=(items)
    self.rotation_sequence = items.to_json
  end

  # 保存済みの並び順と、現在の担当ポストを突き合わせて正規化したものを返す
  # (rotation_sequence自体は更新しない)。
  # ・既に脱退した(担当ポストから外れた)ポストの項目は取り除く
  # ・並び順にまだ登場していない担当ポストは末尾に追加する
  # ・並び順が未設定(空)の場合は、担当ポストの登録順がそのまま使われる
  #   ＝ 従来通り「登録順×必要人数」で自動的に並ぶ動作と完全に一致する
  def normalized_sequence_items(current_posts = posts.to_a)
    current_post_ids = current_posts.map(&:id)

    items = sequence_items.select do |item|
      item["type"] == "rest" || current_post_ids.include?(item["post_id"])
    end

    seen_post_ids = items.filter_map { |item| item["post_id"] if item["type"] == "post" }
    missing_posts = current_posts.reject { |post| seen_post_ids.include?(post.id) }
    missing_posts.each { |post| items << { "type" => "post", "post_id" => post.id } }

    items
  end
end
