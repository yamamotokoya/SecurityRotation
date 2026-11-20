# 「使ってみて、どうですか」の一言の欄を、試用のアンケートに作り替える(Feedback の先頭)。
# - 選ぶ質問4つの答え(time_saved・daily_headcount・site_kind・next_plan)。今ある行(一言だけ)は空のまま
# - publish_ok: 名前や会社名を出さずに、紹介ページに載せてよいか
# - trial_extended: この答えで試用を延ばしたか
# - 一言(body)は任意にする(空でも保存できる)。戻すときは、空の一言を "" にしてから空を許さない形に戻す
class AddSurveyAnswersToFeedbacks < ActiveRecord::Migration[8.1]
  COLUMNS = %i[time_saved daily_headcount site_kind next_plan].freeze

  def up
    COLUMNS.each { |column| add_column :feedbacks, column, :string }
    add_column :feedbacks, :publish_ok, :boolean, default: false, null: false
    add_column :feedbacks, :trial_extended, :boolean, default: false, null: false
    change_column_null :feedbacks, :body, true
  end

  def down
    execute "UPDATE feedbacks SET body = '' WHERE body IS NULL"
    change_column_null :feedbacks, :body, false
    remove_column :feedbacks, :trial_extended
    remove_column :feedbacks, :publish_ok
    COLUMNS.reverse_each { |column| remove_column :feedbacks, column }
  end
end
