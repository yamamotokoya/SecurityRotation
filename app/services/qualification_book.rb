# スタッフが持つ資格を、複数人ぶんまとめて読み込んで引けるようにする
# (自動配置や画面表示で、1人ずつ資格を問い合わせないため)
class QualificationBook
  def initialize(staffs)
    @by_staff = staffs.empty? ? {} : StaffQualification
      .where(staff_id: staffs.map(&:id))
      .includes(:qualification)
      .group_by(&:staff_id)
  end

  def qualified?(staff, qualification_id)
    Array(@by_staff[staff.id]).any? { |sq| sq.qualification_id == qualification_id }
  end

  def names_for(staff)
    Array(@by_staff[staff.id]).map { |sq| sq.qualification.name }.sort
  end

  # requirements(PostQualificationRequirementの配列)ごとに、
  # staffs の中の有資格者数を数える。戻り値: [[requirement, 人数], ...]
  def coverage(requirements, staffs)
    requirements.map { |req| [ req, staffs.count { |s| qualified?(s, req.qualification_id) } ] }
  end

  # ポストIDごとの必要資格(資格名を一緒に読み込む)
  def self.requirements_by_post(post_ids)
    PostQualificationRequirement.where(post_id: post_ids).includes(:qualification).group_by(&:post_id)
  end
end
