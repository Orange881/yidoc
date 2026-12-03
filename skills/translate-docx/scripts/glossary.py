import re
import unicodedata

ALIASES = {"英文":"en","英语":"en","english":"en","中文":"zh","汉语":"zh","chinese":"zh","简体中文":"zh-cn","繁体中文":"zh-tw","日语":"ja","日文":"ja","japanese":"ja","法语":"fr","法文":"fr","德语":"de","德文":"de","韩语":"ko","韩文":"ko","俄语":"ru","俄文":"ru","西班牙语":"es","泰语":"th"}


def normalized(s):
    return unicodedata.normalize("NFKC", s).strip().casefold()


def lookup(entries, text, language):
    lang = ALIASES.get(normalized(language), normalized(language))
    haystack = normalized(text)
    matches = {}
    for entry in entries:
        term, translation = entry["source"].strip(), entry["translation"].strip()
        target = normalized(entry.get("language",""))
        target = ALIASES.get(target, target)
        if not term or not translation or (target and target not in (lang,lang.split("-")[0])):
            continue
        needle = normalized(term)
        pattern = (r"(?<![a-z0-9_])" if needle[0].isascii() and needle[0].isalnum() else "") + re.escape(needle) + (r"(?![a-z0-9_])" if needle[-1].isascii() and needle[-1].isalnum() else "")
        if re.search(pattern, haystack):
            priority = 2 if target==lang and target else 1 if target else 0
            if needle not in matches or priority >= matches[needle][0]:
                matches[needle] = (priority, {"source":term,"translation":translation})
    return [value for _,value in matches.values()]
