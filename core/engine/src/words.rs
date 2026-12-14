//! Words that end up in output file names, such as "photo (small).jpg": English, or
//! Dutch when `QC_LANG` starts with "nl" (the Mac app passes its own language).

/// `word("small")` is "small", or "klein" in Dutch.
pub fn word(english: &'static str) -> &'static str {
    translate(
        english,
        std::env::var("QC_LANG").is_ok_and(|lang| lang.starts_with("nl")),
    )
}

fn translate(english: &'static str, dutch: bool) -> &'static str {
    if !dutch {
        return english;
    }
    match english {
        "small" => "klein",
        "merged" => "samengevoegd",
        "cropped" => "bijgesneden",
        "rotated" => "gedraaid",
        "edited" => "bewerkt",
        "searchable" => "doorzoekbaar",
        "clip" => "fragment",
        "page" => "pagina",
        "selection" => "selectie",
        other => other,
    }
}

#[cfg(test)]
mod tests {
    use super::translate;

    #[test]
    fn english_unless_dutch() {
        assert_eq!(translate("small", false), "small");
        assert_eq!(translate("small", true), "klein");
        assert_eq!(translate("page", true), "pagina");
        assert_eq!(translate("unknown", true), "unknown");
    }
}
