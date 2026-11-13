# ★ 追加: 管理者アカウントの作成。ユーザー登録画面は用意していない
# (試験導入では管理者を数名だけ手動で作れば足りるため)。
#   bin/rails "users:create[admin@example.com]"
# を実行すると、パスワードを対話形式で入力できる(確認のため2回)。
# パスワードを忘れたときは
#   bin/rails "users:password[admin@example.com]"
# で設定し直す。
# 運営者(サービスの持ち主)の印は
#   bin/rails "users:operator[owner@example.com]"      (付ける)
#   bin/rails "users:operator_off[owner@example.com]"  (外す)
# で付け外しする。印のある人だけが、上の帯の「数字」(LP を見た人から支払いまで)を見られる。
# 本番では kamal app exec --interactive --reuse "bin/rails users:operator[メールアドレス]"
namespace :users do
  # 入力を画面に出さずに読む。SSH越し(kamal app exec)では改行が "\r" で
  # 届くことがあるので、末尾の改行コードはまとめて取り除く
  def self.read_password(label)
    require "io/console"

    print label
    password = $stdin.noecho(&:gets).to_s.sub(/[\r\n]+\z/, "")
    puts
    password
  end

  def self.ask_new_password
    password = read_password("パスワード: ")
    confirmation = read_password("パスワード（確認）: ")
    abort "2回の入力が一致しませんでした。もう一度実行してください。" unless password == confirmation
    password
  end

  desc "管理者アカウントを作成する"
  task :create, [ :email_address ] => :environment do |_t, args|
    email = args[:email_address].presence || abort("メールアドレスを指定してください: bin/rails \"users:create[admin@example.com]\"")

    # 会社が1つも無ければ(新しいサーバー)、会社「自社」と現場「現場1」を作る
    organization = Organization.first || Organization.create!(name: "自社").tap { |o| o.sites.create!(name: "現場1") }
    user = User.create!(email_address: email, password: ask_new_password, organization:, role: "admin")
    puts "管理者 #{user.email_address} を作成しました（会社: #{organization.name}）。"
  rescue ActiveRecord::RecordInvalid => e
    abort "作成できませんでした: #{e.record.errors.full_messages.join(', ')}"
  end

  desc "管理者のパスワードを設定し直す"
  task :password, [ :email_address ] => :environment do |_t, args|
    email = args[:email_address].presence || abort("メールアドレスを指定してください: bin/rails \"users:password[admin@example.com]\"")
    user = User.find_by(email_address: email) || abort("#{email} の管理者は見つかりませんでした。")

    user.update!(password: ask_new_password)
    user.sessions.destroy_all
    puts "#{user.email_address} のパスワードを設定し直しました。"
  rescue ActiveRecord::RecordInvalid => e
    abort "設定できませんでした: #{e.record.errors.full_messages.join(', ')}"
  end

  desc "運営者の印を付ける(数字の画面を見られるようにする)"
  task :operator, [ :email_address ] => :environment do |_t, args|
    email = args[:email_address].presence || abort("メールアドレスを指定してください: bin/rails \"users:operator[owner@example.com]\"")
    user = User.find_by(email_address: email.strip.downcase) || abort("#{email} のユーザーは見つかりませんでした。")

    user.update!(operator: true)
    puts "#{user.email_address} を運営者にしました。上の帯の「数字」から見られます。"
  end

  desc "運営者の印を外す"
  task :operator_off, [ :email_address ] => :environment do |_t, args|
    email = args[:email_address].presence || abort("メールアドレスを指定してください: bin/rails \"users:operator_off[owner@example.com]\"")
    user = User.find_by(email_address: email.strip.downcase) || abort("#{email} のユーザーは見つかりませんでした。")

    user.update!(operator: false)
    puts "#{user.email_address} の運営者の印を外しました。"
  end
end
