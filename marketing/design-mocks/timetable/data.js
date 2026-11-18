// 時間割デザイン案(見本)で使う架空のデータ。3案とも同じデータを使う。
// 30分交代・8:00〜12:00・今は 9:40(9:30〜10:00 のコマ)。
(function () {
  const slots = ["8:00", "8:30", "9:00", "9:30", "10:00", "10:30", "11:00", "11:30", "12:00"];

  // 班ごとに、配置場所と休憩をローテーション順に回す(1コマずつ次へ進む)
  function build(name, posts, staff) {
    const seq = posts.concat(Array(staff.length - posts.length).fill(null)); // null = 休憩
    const grid = staff.map((_, i) =>
      Array.from({ length: slots.length - 1 }, (_, t) => seq[(i + t) % seq.length])
    );
    return { name, posts, staff, grid };
  }

  const groups = [
    build("ゲート班", ["正面ゲート", "東ゲート", "案内所", "防災センター"],
      ["佐藤", "鈴木", "高橋", "田中", "伊藤", "渡辺"]),
    build("駐車場班", ["駐車場入口", "駐車場出口", "搬入口"],
      ["山本", "中村", "小林", "加藤"]),
  ];

  // 紙の表で使う略称(案C)
  const short = {
    "正面ゲート": "正面", "東ゲート": "東門", "案内所": "案内", "防災センター": "防災",
    "駐車場入口": "駐入", "駐車場出口": "駐出", "搬入口": "搬入",
  };

  const R = {
    date: "11月18日(水)",
    now: "9:40",
    nowIndex: 3,
    slots,
    groups,
    short,
    count: slots.length - 1,
    slotText: (t) => `${slots[t]}〜${slots[t + 1]}`,
    whoAt: (g, post, t) => g.staff.filter((_, i) => g.grid[i][t] === post),
    resting: (g, t) => g.staff.filter((_, i) => g.grid[i][t] === null),
    // その人の、t以降で最初の休憩のコマ
    nextRest: (g, i, t) => {
      for (let k = t; k < slots.length - 1; k++) if (g.grid[i][k] === null) return k;
      return -1;
    },
    // 名前から班と列番号
    find: (name) => {
      for (const g of groups) {
        const i = g.staff.indexOf(name);
        if (i >= 0) return { g, i };
      }
      return null;
    },
    allStaff: () => groups.flatMap((g) => g.staff),
    // 画面の切り替え(#place / #person / #share)
    screen: () => {
      const k = location.hash.slice(1).split("&")[0];
      return ["place", "person", "share"].includes(k) ? k : "place";
    },
    minutesLeft: 20, // 9:40 から次の交代(10:00)まで
    // 共有リンクで選んでいる人(#share&name=高橋 のように渡せる。既定は田中)
    shareName: () => {
      const m = decodeURIComponent(location.hash).match(/name=([^&]+)/);
      return m ? m[1] : "田中";
    },
    logo: (size = 26, onDark = true) => {
      const main = onDark ? "#FFFFFF" : "#14213D", sub = onDark ? "#3B4F78" : "#C9D3E6";
      let s = `<svg width="${size}" height="${size}" viewBox="0 0 48 48" aria-hidden="true">`;
      [4, 18, 32].forEach((y, r) => [4, 18, 32].forEach((x, c) => {
        const f = r === 2 && c === 2 ? "#F28C28" : r === c ? main : sub;
        s += `<rect x="${x}" y="${y}" width="12" height="12" rx="3" fill="${f}"/>`;
      }));
      return s + "</svg>";
    },
  };
  window.ROTA = R;
})();
