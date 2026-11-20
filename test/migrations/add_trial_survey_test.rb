require "test_helper"
require Rails.root.join("db/migrate/20261120090000_add_trial_survey_to_organizations")
require Rails.root.join("db/migrate/20261120090100_add_survey_answers_to_feedbacks")

# 試用を「2週間＋アンケートで2週間延長」にするときのマイグレーション
class AddTrialSurveyTest < ActiveSupport::TestCase
  def migrate(klass, direction)
    ActiveRecord::Migration.suppress_messages { klass.new.migrate(direction) }
    [ Organization, Feedback ].each(&:reset_column_information)
  end

  teardown { [ Organization, Feedback ].each(&:reset_column_information) }

  test "今ある会社の申し込んだ日時は、試用の終わる日時の30日前で埋める。試用の日の無い会社は空のまま" do
    ends_at = Time.zone.local(2026, 12, 2, 15, 33, 23)
    migrate(AddSurveyAnswersToFeedbacks, :down)
    migrate(AddTrialSurveyToOrganizations, :down)
    conn = ActiveRecord::Base.connection
    conn.execute("UPDATE organizations SET trial_ends_at = '#{ends_at.utc.to_fs(:db)}' WHERE id = #{organizations(:one).id}")
    conn.execute("UPDATE organizations SET trial_ends_at = NULL WHERE id = #{organizations(:other).id}")

    migrate(AddTrialSurveyToOrganizations, :up)
    migrate(AddSurveyAnswersToFeedbacks, :up)
    assert_equal ends_at - 30.days, organizations(:one).reload.trial_started_at
    assert_equal ends_at, organizations(:one).trial_ends_at
    assert_nil organizations(:other).reload.trial_started_at
    assert_nil organizations(:one).trial_extended_at
  end

  test "戻すとき、空の一言は \"\" にしてから空を許さない形に戻す" do
    feedback = Feedback.unscoped.create!(organization: organizations(:one), email_address: "a@example.com", plan_status: "trial",
                                         time_saved: "less", daily_headcount: "11_20", site_kind: "facility", next_plan: "free")
    assert_nil feedback.body
    migrate(AddSurveyAnswersToFeedbacks, :down)
    assert_equal "", ActiveRecord::Base.connection.select_value("SELECT body FROM feedbacks WHERE id = #{feedback.id}")
    assert_not Feedback.columns_hash["body"].null
    migrate(AddSurveyAnswersToFeedbacks, :up)
    assert Feedback.columns_hash["body"].null
  end
end
