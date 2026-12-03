import io
import unittest
from unittest.mock import patch

from docx import Document
from docx.enum.table import WD_ROW_HEIGHT_RULE
from docx.shared import Pt

from formats import word_pdf
from layout_review import inspect_pages, review


def table_document(text):
    doc = Document()
    row = doc.add_table(rows=1, cols=1).rows[0]
    row.height, row.height_rule = Pt(19), WD_ROW_HEIGHT_RULE.EXACTLY
    row.cells[0].text = text
    doc.add_page_break()
    doc.add_paragraph("Second page")
    out = io.BytesIO()
    doc.save(out)
    return out.getvalue()


class LayoutReviewTests(unittest.TestCase):
    def test_chinese_text_is_present_in_the_rendered_pdf(self):
        pdf = word_pdf(table_document("蓝色台灯重 24 克。"))
        self.assertIn("蓝色台灯重24克。", inspect_pages(pdf)[0].text)

    def test_clipped_table_is_rerendered_and_tail_becomes_visible(self):
        source = word_pdf(table_document("Lamp"))
        word = table_document("Instructions for this component. " * 24 + "Tail marker.")
        original = word_pdf(word)
        self.assertNotIn("Tailmarker.", inspect_pages(original)[0].text)
        fixed, pdf, summary = review(word, source, None, original)
        self.assertNotEqual(fixed, word)
        self.assertIn("Tailmarker.", inspect_pages(pdf)[0].text)
        self.assertIn("已放宽固定行高", summary)

    def test_visual_finding_is_rechecked_on_every_page(self):
        word = table_document("Lamp")
        pdf = word_pdf(word)
        finding = {"issues":["表格裁切"], "fixes":[{"action":"grow_row", "quote":"Lamp"}]}
        with patch("layout_review.ask", side_effect=[finding] + [{"issues":[]}] * 3) as model:
            fixed, _, summary = review(word, pdf, {"model":"test"}, pdf)
        self.assertNotEqual(word, fixed)
        self.assertEqual([c.args[2]["page"] for c in model.call_args_list], [1, 2, 1, 2])
        self.assertIn("重新验收", summary)
