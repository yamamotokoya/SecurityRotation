require "test_helper"

# 会社を消すと、その会社のスタッフ・資格・出勤の記録などが消え、ほかの会社の分は残る(Organization の先頭の関連のコメント)
class OrganizationDestroyTest < ActiveSupport::TestCase
  setup { Current.reset }
  teardown { Current.reset }

  # 現場・スタッフ・資格・出勤の記録・配置場所の必要な資格・時間割のコマをひとそろい作る
  def build_company(label)
    organization = Organization.create!(name: label, plan: "personal")
    site = organization.sites.create!(name: "#{label}の現場")
    user = organization.users.create!(email_address: "#{label}@example.com", password: "password1", role: "admin")
    Feedback.unscoped.create!(organization:, user:, email_address: user.email_address, body: "#{label}の一言", plan_status: "trial",
                            time_saved: "less", daily_headcount: "11_20", site_kind: "facility", next_plan: "free")
    Current.set(site:) do
      qualification = Qualification.create!(name: "#{label}の資格")
      staff = Staff.create!(name: "#{label}のスタッフ", employee_number: "#{label}-1", qualifications: [ qualification ])
      WorkHistory.create!(staff:, work_date: Date.current)
      WorkHistory.create!(staff: nil, staff_name: "#{label}の退職者", work_date: Date.current) # 名簿から消した人の控え
      post = Post.create!(name: "#{label}の門", rotation_type: "single_post")
      post.post_qualification_requirements.create!(qualification:, required_count: 1)
      group = RotationGroup.create!(name: "#{label}の班")
      group.schedule_slots.create!(staff:, post:, start_time: "09:00", end_time: "10:00", work_date: Date.current)
      { organization:, site:, staff:, qualification:, post:, group: }
    end
  end

  def counts_for(company)
    org_id = company[:organization].id
    site_id = company[:site].id
    {
      staffs: Staff.unscoped.where(organization_id: org_id).count,
      qualifications: Qualification.unscoped.where(organization_id: org_id).count,
      work_histories: WorkHistory.unscoped.where(site_id:).count,
      staff_qualifications: StaffQualification.unscoped.where(staff_id: company[:staff].id).count,
      site_staffs: SiteStaff.unscoped.where(site_id:).count,
      schedule_slots: ScheduleSlot.unscoped.where(staff_id: company[:staff].id).count,
      requirements: PostQualificationRequirement.unscoped.where(qualification_id: company[:qualification].id).count,
      sites: Site.where(organization_id: org_id).count,
      users: User.where(organization_id: org_id).count,
      feedbacks: Feedback.unscoped.where(organization_id: org_id).count
    }
  end

  test "会社を1つ消すと、その会社の分だけが消え、もう1つの会社の分は残る" do
    gone = build_company("消す会社")
    kept = build_company("残す会社")
    kept_before = counts_for(kept)
    assert kept_before.values.all?(&:positive?), kept_before.inspect

    gone[:organization].destroy!

    assert counts_for(gone).values.all?(&:zero?), counts_for(gone).inspect
    assert_equal kept_before, counts_for(kept)
    assert Organization.exists?(kept[:organization].id)
  end

  test "別の会社の現場を開いたまま(画面のリクエストの中で)消しても、消し残しも、別の会社の行への手出しも無い" do
    gone = build_company("消す会社")
    kept = build_company("残す会社")
    kept_before = counts_for(kept)

    Current.set(site: kept[:site], tenant_required: true) { gone[:organization].destroy! }

    assert counts_for(gone).values.all?(&:zero?), counts_for(gone).inspect
    assert_equal kept_before, counts_for(kept)
  end
end
