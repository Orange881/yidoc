import unittest
from unittest.mock import patch

from translator import checked_stage


class TranslationRepairTests(unittest.TestCase):
    def test_repairs_missing_runs_without_replacing_valid_rows(self):
        data = {"paragraphs": [["Close ", "lid"], ["24 grams"]],
                "draft": [["关闭", "盖子"], ["24 克"]]}
        replies = [[["关闭盖子"], ["24 克"]], {"0.1": "盖子"}, {"0.0": "合上"}]
        with patch("translator.ask", side_effect=replies) as model:
            self.assertEqual(checked_stage({}, "校对", data), [["合上", "盖子"], ["24 克"]])
        first, second = [call.args[2] for call in model.call_args_list[1:]]
        self.assertEqual(first["draft"], {"0": ["关闭", "盖子"]})
        self.assertEqual(first["slots"], {"0.0": "Close ", "0.1": "lid"})
        self.assertEqual(second["slots"], {"0.0": "Close "})

    def test_wrong_row_count_never_shifts_text_between_paragraphs(self):
        data = {"paragraphs": [["red"], ["blue"]]}
        with patch("translator.ask", side_effect=[[["蓝"]], {"1.0": "蓝", "0.0": "红"}]):
            self.assertEqual(checked_stage({}, "翻译", data), [["红"], ["蓝"]])

    def test_chinese_proof_can_absorb_a_split_article_in_a_53_row_batch(self):
        texts = [["Label"] for _ in range(53)]
        texts[20] = ["If necessary, ", "predilate", " the ", "femoro", "-iliac vessel."]
        draft = [["标签"] for _ in texts]
        draft[20] = ["如有必要，", "预扩张", "", "股", "-髂血管。"]
        def model(config, instructions, data):
            if "slots" not in data:
                return draft[:-1]
            repaired = {}
            for key in data["slots"]:
                paragraph, run = map(int, key.split("."))
                repaired[key] = draft[paragraph][run]
            return repaired
        with patch("translator.ask", side_effect=model):
            self.assertEqual(checked_stage({}, "校对", {"paragraphs":texts,"draft":draft}), draft)

    def test_explicit_empty_translation_of_whole_paragraph_is_rejected(self):
        with patch("translator.ask", side_effect=[[], {"0.0":"", "0.1":" "}]):
            with self.assertRaisesRegex(ValueError, "第 1 段"):
                checked_stage({}, "翻译", {"paragraphs":[["red", " light"]]})

    def test_persistent_omission_reports_the_missing_run(self):
        with patch("translator.ask", side_effect=[[], {}]):
            with self.assertRaisesRegex(ValueError, "第 1 段第 1 个格式片段"):
                checked_stage({}, "翻译", {"paragraphs": [["red"]]})
