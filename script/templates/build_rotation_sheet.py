#!/usr/bin/env python3
"""
無料で配る「休憩回しの表」のひな形(rotation-sheet.xlsx)を作る(ROADMAP 2-3)。

配るのは /templates/rotation-sheet(TemplatesController・FreeTemplate の先頭)。
現場の手引きの1本目の記事(/guide/break-rotation)の表と同じ形にしている:
縦に時刻、横に名前(スタッフ)、マスの中に配置場所(休憩も配置場所と同じくマスに書く)。

シート:
  1. 記入例      … 記事と同じ例(入口 → 受付 → 搬入口 → 休憩 を4人で。9:00〜・1コマ20分)。値だけ
  2. 空の表      … 印刷して手書きでも使える。A4 横1枚に収まる
  3. かんたん自動 … 始まりの時刻・1コマの分数・コマの数・ローテーション順・名前を入れると、
                    1コマごとに全員が1つずつ次へ進む表が数式で埋まる。
                    Excel・Google スプレッドシート・Numbers で開けるよう、IF・OR・AND・ISNUMBER・INDEX・MATCH・MOD・LEFT・
                    COUNTA・ROWS・ROW・COLUMN だけを使う(マクロ・新しい関数は使わない)

作り直し方(Gemfile にはライブラリを足さない。openpyxl は手元の Python に入れる):
  python3 -m venv /tmp/rotepon-venv && /tmp/rotepon-venv/bin/pip install openpyxl
  /tmp/rotepon-venv/bin/python script/templates/build_rotation_sheet.py
→ script/templates/rotation-sheet.xlsx を上書きする。中身を変えたら、記事の説明と食い違わないか確かめる。
言葉の決まり: スタッフ・配置場所・ローテーション順・手動で。「最適」「必ず」「公平」と言い切らない。
"""
from datetime import time
from pathlib import Path

from openpyxl import Workbook
from openpyxl.formatting.rule import FormulaRule
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.worksheet.datavalidation import DataValidation

OUT = Path(__file__).resolve().parent / "rotation-sheet.xlsx"

PROMO_TEXT = "この表を毎朝、出勤した人に合わせて自動で作るのがローテポン（https://app.rotepon.com/?utm_source=template）"
PROMO_URL = "https://app.rotepon.com/?utm_source=template"

# 記事と同じ例
ORDER = ["入口", "受付", "搬入口", "休憩"]
STAFFS = ["佐藤", "鈴木", "高橋", "田中"]

# 色(ローテポンの紺を見出しに。ほかは落ち着いた色)
NAVY = "14213D"
NAVY_SOFT = "3B4F78"
MUTED = "5B6577"
LINE = "9AA5B8"      # 印刷して見える濃さの罫線
INPUT_FILL = "EEF2F8"  # 入れるマス
PLACE_FILLS = {"入口": "E6EDF8", "受付": "E7F2EB", "搬入口": "F8F0E2", "休憩": "EEEFF2"}
REST_FILL = "EEEFF2"

FONT_NAME = "游ゴシック"


def font(size=11, bold=False, color="1F2633", underline=None):
    return Font(name=FONT_NAME, size=size, bold=bold, color=color, underline=underline)


def fill(color):
    return PatternFill("solid", fgColor=color)


THIN = Side(style="thin", color=LINE)
BOX = Border(left=THIN, right=THIN, top=THIN, bottom=THIN)
CENTER = Alignment(horizontal="center", vertical="center")
LEFT = Alignment(horizontal="left", vertical="center")
WRAP = Alignment(horizontal="left", vertical="top", wrap_text=True)
TIME_FORMAT = 'h:mm"〜"'


def title(ws, text, row=1):
    cell = ws.cell(row=row, column=1, value=text)
    cell.font = font(16, bold=True, color=NAVY)
    ws.row_dimensions[row].height = 28


def note(ws, row, text, color=MUTED, size=10, bold=False):
    cell = ws.cell(row=row, column=1, value=text)
    cell.font = font(size, bold=bold, color=color)
    cell.alignment = LEFT
    return cell


def promo(ws, row):
    cell = ws.cell(row=row, column=1, value=PROMO_TEXT)
    cell.hyperlink = PROMO_URL
    cell.font = font(10, color=NAVY, underline="single")
    cell.alignment = LEFT


def header_cell(cell, text):
    cell.value = text
    cell.font = font(11, bold=True, color="FFFFFF")
    cell.fill = fill(NAVY)
    cell.alignment = CENTER
    cell.border = BOX


def print_setup(ws, fit_height):
    ws.page_setup.orientation = "landscape"
    ws.page_setup.paperSize = ws.PAPERSIZE_A4
    ws.sheet_properties.pageSetUpPr.fitToPage = True
    ws.page_setup.fitToWidth = 1
    ws.page_setup.fitToHeight = fit_height  # 0 は「縦は何枚でも」
    ws.print_options.horizontalCentered = True
    ws.page_margins.left = ws.page_margins.right = 0.4
    ws.page_margins.top = ws.page_margins.bottom = 0.4
    ws.page_margins.header = ws.page_margins.footer = 0.2
    ws.sheet_view.showGridLines = False


def build_example(wb):
    ws = wb.active
    ws.title = "記入例"
    title(ws, "休憩回しの表（記入例）")
    note(ws, 2, "3か所（入口・受付・搬入口）＋休憩1枠を、4人で回す例です。1コマ20分。名前は例です。", color="1F2633", size=11)
    note(ws, 3, "ローテーション順：入口 → 受付 → 搬入口 → 休憩（1コマごとに、全員が1つずつ次へ進みます）", color=NAVY, size=11, bold=True)

    head = 5
    header_cell(ws.cell(row=head, column=1), "時刻")
    for i, name in enumerate(STAFFS):
        header_cell(ws.cell(row=head, column=2 + i), name)
    ws.row_dimensions[head].height = 26

    times = [time(9 + (20 * t) // 60, (20 * t) % 60) for t in range(10)]  # 9:00〜12:00
    for t, start in enumerate(times):
        row = head + 1 + t
        cell = ws.cell(row=row, column=1, value=start)
        cell.number_format = TIME_FORMAT
        cell.font = font(11, color=MUTED)
        cell.alignment = CENTER
        cell.border = BOX
        for i in range(len(STAFFS)):
            place = ORDER[(i + t) % len(ORDER)]
            cell = ws.cell(row=row, column=2 + i, value=place)
            cell.fill = fill(PLACE_FILLS[place])
            cell.font = font(11, bold=place != "休憩", color=MUTED if place == "休憩" else "1F2633")
            cell.alignment = CENTER
            cell.border = BOX
        ws.row_dimensions[row].height = 22

    row = head + len(times) + 2
    lines = [
        "佐藤さんは 9:00 に入口から始めて、9:40 に搬入口、10:00 に休憩、10:20 にまた入口に戻ります。",
        "4人で4つの枠（3か所＋休憩）を回るので、4コマで1周です。1コマ20分なら1周は80分。1人が休憩に入るのは80分ごとです。",
        "1周の長さ ＝ 1コマの長さ × 枠の数（配置場所の数 ＋ 休憩の枠の数）",
        "この例は、いちばん小さな形です。名前・配置場所・時刻は、自分の現場に合わせて書き換えてください。",
        "白紙から書くときは「空の表」、配置場所と名前を入れて表を埋めたいときは「かんたん自動」のシートを使えます。",
    ]
    for offset, text in enumerate(lines):
        note(ws, row + offset, text, color=NAVY if offset == 2 else "1F2633", size=10, bold=offset == 2)
    promo(ws, row + len(lines) + 1)

    ws.column_dimensions["A"].width = 12
    for col in "BCDE":
        ws.column_dimensions[col].width = 16
    ws.freeze_panes = "B6"
    print_setup(ws, fit_height=1)
    ws.print_area = f"A1:L{row + len(lines) + 1}"


def build_blank(wb):
    ws = wb.create_sheet("空の表")
    names = 10
    rows = 18
    last_col = 1 + names

    title(ws, "休憩回しの表")
    # 日付・現場・班・1コマ(手書きの欄)
    labels = [(1, "日付"), (4, "現場"), (7, "班"), (9, "1コマ")]
    for col, label in labels:
        cell = ws.cell(row=2, column=col, value=label)
        cell.font = font(10, bold=True, color=NAVY)
        cell.alignment = Alignment(horizontal="right", vertical="bottom")
    under = Border(bottom=Side(style="thin", color=NAVY_SOFT))
    for start, end in [(2, 3), (5, 6), (8, 8), (10, 10)]:
        for col in range(start, end + 1):
            ws.cell(row=2, column=col).border = under
    ws.cell(row=2, column=11, value="分").font = font(10, color=NAVY)
    ws.cell(row=2, column=11).alignment = Alignment(horizontal="left", vertical="bottom")
    ws.row_dimensions[2].height = 24

    # ローテーション順(左から)
    cell = ws.cell(row=4, column=1, value="ローテーション順")
    cell.font = font(9, bold=True, color=NAVY)
    cell.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
    for col in range(2, last_col + 1):
        box = ws.cell(row=4, column=col)
        box.border = BOX
        box.fill = fill(INPUT_FILL)
    ws.row_dimensions[4].height = 26

    head = 6
    header_cell(ws.cell(row=head, column=1), "時刻")
    for col in range(2, last_col + 1):
        cell = ws.cell(row=head, column=col)
        cell.border = BOX
        cell.fill = fill(INPUT_FILL)
    ws.row_dimensions[head].height = 30
    for r in range(head + 1, head + 1 + rows):
        for col in range(1, last_col + 1):
            ws.cell(row=r, column=col).border = BOX
        ws.row_dimensions[r].height = 22

    row = head + rows + 2
    note(ws, row, "使い方：上の段にローテーション順を左から、色の付いた段に名前を、左の列に時刻を書きます。"
                  "マスには配置場所を書きます（休憩も1つの配置場所と同じく書きます）。", color="1F2633", size=9)
    note(ws, row + 1, "1コマごとに、全員がローテーション順の次へ1つずつ進むように、1つずつずらして書くと回ります"
                      "（「記入例」のシートを参照）。", color="1F2633", size=9)
    promo(ws, row + 2)
    ws.cell(row=row + 2, column=1).font = font(9, color=NAVY, underline="single")

    ws.column_dimensions["A"].width = 10
    for col in range(2, last_col + 1):
        ws.column_dimensions[ws.cell(row=1, column=col).column_letter].width = 12.5
    print_setup(ws, fit_height=1)
    ws.print_area = f"A1:{ws.cell(row=1, column=last_col).column_letter}{row + 2}"


def build_auto(wb):
    ws = wb.create_sheet("かんたん自動")
    max_cols = 12   # ローテーション順の枠・名前は12まで(B〜M)
    max_rows = 30   # コマは30まで
    first = "B"
    last = ws.cell(row=1, column=1 + max_cols).column_letter  # M

    title(ws, "休憩回しの表（かんたん自動）")
    howto = [
        "表が空のときは、Excel の上の黄色い帯の「編集を有効にする」を押してください（スマホのプレビューでは計算されません。"
        "Excel・Google スプレッドシート・Numbers で開いてください）。",
        "① 色の付いたマスに、始まりの時刻・1コマの分数・コマの数を入れます。",
        "② 「ローテーション順」に、配置場所を回る順に左から入れます。休憩も1枠として入れます（例：入口・受付・搬入口・休憩）。途中の空いたマスは飛ばします。",
        "③ 「時刻」の右に名前を入れると、1コマごとに全員が1つずつ次へ進む表が埋まります。左の人から、ローテーション順の1つ目・2つ目…で始まります。",
        "名前の数と枠の数はそろえてください。人が多い日は休憩の枠を足します。表のマスは手動で書き換えてもかまいません"
        "（書き換えたマスの数式は消えます。戻すときは、となりのマスをコピーして貼り付けます）。",
    ]
    for offset, text in enumerate(howto):
        note(ws, 2 + offset, text, color="1F2633", size=10)

    # 入れる欄
    settings_row = 7
    inputs = [(1, "始まりの時刻", 2, time(9, 0), "h:mm"), (3, "1コマ（分）", 4, 20, "0"), (5, "コマの数", 6, 12, "0")]
    for label_col, label, value_col, value, fmt in inputs:
        cell = ws.cell(row=settings_row, column=label_col, value=label)
        cell.font = font(10, bold=True, color=NAVY)
        cell.alignment = Alignment(horizontal="right", vertical="center")
        cell = ws.cell(row=settings_row, column=value_col, value=value)
        cell.number_format = fmt
        cell.fill = fill(INPUT_FILL)
        cell.border = BOX
        cell.font = font(11, bold=True)
        cell.alignment = CENTER
    cell = ws.cell(row=settings_row, column=7, value=f"（コマは{max_rows}まで）")
    cell.font = font(9, color=MUTED)
    ws.row_dimensions[settings_row].height = 24

    dv = DataValidation(type="whole", operator="between", formula1="1", formula2=str(max_rows), allow_blank=True,
                        showErrorMessage=True, errorTitle="コマの数", error=f"1〜{max_rows}の数を入れてください。")
    ws.add_data_validation(dv)
    dv.add("F7")
    dv_min = DataValidation(type="whole", operator="between", formula1="1", formula2="600", allow_blank=True,
                            showErrorMessage=True, errorTitle="1コマ（分）", error="1〜600の分数を入れてください。")
    ws.add_data_validation(dv_min)
    dv_min.add("D7")

    order_row = 9
    cell = ws.cell(row=order_row, column=1, value="ローテーション順")
    cell.font = font(9, bold=True, color=NAVY)
    cell.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
    for i in range(max_cols):
        cell = ws.cell(row=order_row, column=2 + i, value=ORDER[i] if i < len(ORDER) else None)
        cell.fill = fill(INPUT_FILL)
        cell.border = BOX
        cell.font = font(11, bold=True)
        cell.alignment = CENTER
    ws.row_dimensions[order_row].height = 26

    order_range = f"${first}${order_row}:${last}${order_row}"
    head = 12
    names_range = f"${first}${head}:${last}${head}"
    # 計算用の行(隠す): ローテーション順の各マスが、空きを飛ばして何番目の枠か。空のマスは空。
    # 表のマスは「k 番目の枠」を MATCH で探すので、ローテーション順の途中が空いていても詰めて回る
    # (新しい関数を使わずに空きを飛ばすため。FILTER などは古い Excel・Numbers で使えない)
    index_row = 11
    for i in range(max_cols):
        col_letter = ws.cell(row=1, column=2 + i).column_letter
        cell = ws.cell(row=index_row, column=2 + i,
                       value=f'=IF({col_letter}${order_row}="","",COUNTA(${first}${order_row}:{col_letter}${order_row}))')
        cell.font = font(8, color=MUTED)
    ws.cell(row=index_row, column=1, value="（計算用）").font = font(8, color=MUTED)
    ws.row_dimensions[index_row].hidden = True
    index_range = f"${first}${index_row}:${last}${index_row}"

    # 名前と枠の数の確かめ(そろっていれば1周の長さを出す。コマの数が多すぎるときは先にそれを出す)
    check = (
        f'=IF(AND(ISNUMBER($F${settings_row}),$F${settings_row}>{max_rows}),"コマの数は{max_rows}までです（{max_rows + 1}コマ目からは表に出ません）。",'
        f'IF(COUNTA({names_range})=0,"",IF(COUNTA({names_range})=COUNTA({order_range}),'
        f'"名前 "&COUNTA({names_range})&" 人・枠 "&COUNTA({order_range})&" つ。"&COUNTA({order_range})&" コマで1周"'
        f'&IF($D${settings_row}="",""," （"&COUNTA({order_range})*$D${settings_row}&" 分）")&"です。",'
        f'"名前（"&COUNTA({names_range})&" 人）と、ローテーション順の枠の数（"&COUNTA({order_range})&" つ）がちがいます。'
        f'同じ配置場所に2人入るコマや、空く配置場所が出ます。")))'
    )
    cell = ws.cell(row=10, column=1, value=check)
    cell.font = font(10, bold=True, color=NAVY)
    cell.alignment = LEFT

    header_cell(ws.cell(row=head, column=1), "時刻")
    for i in range(max_cols):
        cell = ws.cell(row=head, column=2 + i, value=STAFFS[i] if i < len(STAFFS) else None)
        cell.fill = fill(INPUT_FILL)
        cell.border = BOX
        cell.font = font(11, bold=True, color=NAVY)
        cell.alignment = CENTER
    ws.row_dimensions[head].height = 26

    top = head + 1
    for t in range(max_rows):
        row = top + t
        # 時刻: 始まりの時刻 ＋ (何コマ目 − 1) × 1コマの分数。コマの数を超えた行は空(何コマ目は見出しの行からの距離)
        cell = ws.cell(row=row, column=1, value=(
            f'=IF(OR($B${settings_row}="",$D${settings_row}="",ROW()-ROW($A${head})>$F${settings_row}),"",'
            f'$B${settings_row}+(ROW()-ROW($A${head})-1)*$D${settings_row}/1440)'
        ))
        cell.number_format = TIME_FORMAT
        cell.font = font(11, color=MUTED)
        cell.alignment = CENTER
        cell.border = BOX
        for i in range(max_cols):
            col_letter = ws.cell(row=1, column=2 + i).column_letter
            # 左から i 人目・上から t コマ目は、ローテーション順の (i + t) を枠の数で割った余り番目(0から数える)。
            # i・t は見出し(時刻の行)からの距離で数える。自分のセルを引数に入れると、Google スプレッドシートなどで
            # 循環参照と見なされることがあるので、ROW()・COLUMN() は引数なしで使う。
            # 末尾の &"" は、参照先が空のときに 0 と出さないため
            formula = (
                f'=IF(OR({col_letter}${head}="",$A{row}="",COUNTA({order_range})=0),"",'
                f"INDEX({order_range},1,MATCH(MOD(COLUMN()-COLUMN($A${head})-1+ROW()-ROW($A${head})-1,"
                f"COUNTA({order_range}))+1,{index_range},0))&\"\")"
            )
            cell = ws.cell(row=row, column=2 + i, value=formula)
            cell.font = font(11, bold=True)
            cell.alignment = CENTER
            cell.border = BOX
        ws.row_dimensions[row].height = 20

    table = f"{first}{top}:{last}{top + max_rows - 1}"
    ws.conditional_formatting.add(table, FormulaRule(formula=[f'LEFT({first}{top},2)="休憩"'], fill=fill(REST_FILL),
                                                     font=Font(color=MUTED, bold=False)))

    promo(ws, top + max_rows + 1)

    ws.column_dimensions["A"].width = 11
    for i in range(max_cols):
        ws.column_dimensions[ws.cell(row=1, column=2 + i).column_letter].width = 10
    ws.freeze_panes = f"B{top}"
    print_setup(ws, fit_height=0)
    ws.print_area = f"A1:{last}{top + max_rows + 1}"
    ws.print_title_rows = f"{head}:{head}"


def main():
    wb = Workbook()
    build_example(wb)
    build_blank(wb)
    build_auto(wb)
    wb.active = 0
    # openpyxl は数式の計算結果を書かないので、開いたときに計算し直してもらう
    wb.calculation.fullCalcOnLoad = True
    wb.properties.title = "休憩回しの表のひな形"
    wb.properties.creator = "ローテポン"
    wb.properties.lastModifiedBy = "ローテポン"
    wb.save(OUT)
    print(f"wrote {OUT}")


if __name__ == "__main__":
    main()
