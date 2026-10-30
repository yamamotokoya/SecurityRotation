# ★ 追加: 管理者アカウントの作成。ユーザー登録画面は用意していない
# (試験導入では管理者を数名だけ手動で作れば足りるため)。
#   bin/rails "users:create[admin@example.com]"
# を実行すると、パスワードを対話形式で入力できる。
namespace :users do
  desc "管理者アカウントを作成する"
  task :create, [ :email_address ] => :environment do |_t, args|
    require "io/console"

    email = args[:email_address].presence || abort("メールアドレスを指定してください: bin/rails \"users:create[admin@example.com]\"")
    print "パスワード: "
    password = $stdin.noecho(&:gets).to_s.chomp
    puts

    user = User.create!(email_address: email, password: password)
    puts "管理者 #{user.email_address} を作成しました。"
  rescue ActiveRecord::RecordInvalid => e
    abort "作成できませんでした: #{e.record.errors.full_messages.join(', ')}"
  end
end
