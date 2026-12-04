# 資格(警備なら「施設警備2級」などの検定)。スタッフが持つ資格と、
# ポストごとに必要な有資格者の人数の両方から参照する。
#
# ■ 登録のしかた(2026-12-04 本番の画面の見直し 13。資格だけのページは無くした)
# - 配置場所の登録・編集の「必要な資格」と、スタッフの登録・編集の「持っている資格」で、
#   今ある資格から選ぶか、新しい名前を入れてその場で登録する(named)。
# - 名前は前後の空白(全角も)を外す。同じ会社の中で同じ名前なら、同じ資格として扱う。
# - どの配置場所にもスタッフにも付いていない資格は、配置場所・スタッフの保存・削除のあとに自動で消す
#   (prune_unused!。作り手の決め)。消すのはその会社の資格だけで、ほかの会社の資格には触れない。
class Qualification < ApplicationRecord
  include OrganizationScoped
  include DemoLimited
  demo_limit 20, "資格", "つ"
  has_many :staff_qualifications, dependent: :destroy
  has_many :staffs, through: :staff_qualifications
  has_many :post_qualification_requirements, dependent: :destroy

  before_validation { self.name = self.class.clean_name(name) }
  validates :name, presence: true, uniqueness: { scope: :organization_id }

  def self.clean_name(name) = name.to_s.gsub(/\A[[:space:]]+|[[:space:]]+\z/, "")

  # その名前の資格(今の会社の中)。無ければ作る。名前が空なら nil。
  # 作れなかったとき(見本の上限など)は、保存していない資格を返す(errors に理由)
  def self.named(name)
    name = clean_name(name)
    return if name.empty?

    # 同じ名前を同時に作ったとき(一意の索引)も、できた方を使う
    find_by(name:) || create_or_find_by(name:)
  end

  # 「、」「,」・改行で区切った名前の資格をまとめて(重なりは1つに)。[資格, ...]
  def self.named_list(text)
    text.to_s.split(/[、,，\n]/).map { |name| clean_name(name) }.reject(&:empty?).uniq.map { |name| named(name) }
  end

  # どの配置場所にもスタッフにも付いていない資格を消す。消すのは渡した会社(既定は今の会社)の資格だけ
  def self.prune_unused!(organization = Current.organization)
    return [] unless organization

    unscoped.where(organization_id: organization.id)
            .where.not(id: StaffQualification.unscoped.select(:qualification_id))
            .where.not(id: PostQualificationRequirement.unscoped.select(:qualification_id))
            .destroy_all
  end
end
