# 一緒にできない組み合わせ(NGペア)。現場ごと。
# - 自動配置では、同じ配置場所に入れない(StaffAllocator)。時間割では、同じ時間に同じ配置場所にしない
# - 休憩回しが「ローテーションごと」の現場(Site#shared_relief? が切。Site の先頭)では、同じローテーションにも
#   (名札・休憩回しのどちらでも)入れない(作り手の決め 2026-12-01)。どうしても分けられなければ入れて、
#   配置の画面の「気をつけること」に「NGペアの◯◯さんと◯◯さんが同じローテーション「◯◯」に入っています」を出す
# - 手動で名札を動かして同じ配置場所・同じローテーションに入れるのは止めない(「気をつけること」に出す)
# - 交代ありの配置・交代なしの配置はローテーションではないので、同じ配置場所に入れないだけ
class NgPair < ApplicationRecord
  include SiteScoped
  include DemoLimited
  demo_limit 50, "NGペア", "組"
  belongs_to :staff, class_name: "Staff"
  belongs_to :ng_staff, class_name: "Staff"

  validates :ng_staff_id, uniqueness: { scope: :staff_id, message: "は既にNG指定されています" }
  validate :cannot_ng_myself
  validate :not_registered_the_other_way, :both_staffs_in_site, on: :create

  # このスタッフが関わる NG ペア(どちらの向きで登録していても)
  scope :involving, ->(staff) { where(staff_id: staff.id).or(where(ng_staff_id: staff.id)) }

  # 相手のスタッフ(staff から見たもう一人)
  def partner_of(staff) = staff_id == staff.id ? ng_staff : self.staff

  private

  # A→B があるときに B→A を登録しても意味は同じなので、二重にしない
  def not_registered_the_other_way
    return unless NgPair.exists?(staff_id: ng_staff_id, ng_staff_id: staff_id)

    errors.add(:base, "この2人はすでにNGペアとして登録されています")
  end

  def both_staffs_in_site
    return if staff_id.blank? || ng_staff_id.blank?
    return if SiteStaff.where(site_id:, staff_id: [ staff_id, ng_staff_id ]).count == 2

    errors.add(:base, "この現場のスタッフ同士だけをNGペアにできます")
  end

  def cannot_ng_myself
    if staff_id == ng_staff_id
      errors.add(:ng_staff_id, "に自分自身を指定することはできません")
    end
  end
end
