use serde_json::Value;

/// Apply after projecting the response fields and checking contact consent.
/// Free text can contain contact information even when contact columns are absent.
pub(crate) fn redact_job(job: &mut Value) {
    match job {
        Value::Object(fields) => {
            for (key, value) in fields {
                if !matches!(
                    key.as_str(),
                    "id" | "phoneNumber" | "dob" | "dateOfBirth" | "availableOn"
                ) && !key.ends_with("Id")
                    && !key.ends_with("Ids")
                    && !key.ends_with("At")
                    && !key.ends_with("Until")
                    && !key.ends_with("Date")
                    && !key.ends_with("Url")
                    && !key.starts_with("salary")
                    && !key.starts_with("expectedSalary")
                {
                    redact_job(value);
                }
            }
        }
        Value::Array(values) => values.iter_mut().for_each(redact_job),
        Value::String(text) => redact_text(text),
        _ => {}
    }
}

const HIDDEN: &str = "[contact hidden]";

fn redact_text(text: &mut String) {
    if text.contains('@') {
        let mut clean = String::new();
        let mut start = 0;
        for (at, _) in text.match_indices('@') {
            let local = &text[start..at];
            let left = local.trim_end_matches(|c: char| c.is_alphanumeric() || "._%+-".contains(c));
            let domain = &text[at + 1..];
            let right =
                domain.trim_start_matches(|c: char| c.is_alphanumeric() || ".-".contains(c));
            let host = domain[..domain.len() - right.len()].trim_end_matches('.');
            if left.len() != local.len() && !host.is_empty() {
                clean.push_str(left);
                clean.push_str(HIDDEN);
                start = at + 1 + host.len();
            }
        }
        if start > 0 {
            clean.push_str(&text[start..]);
            *text = clean;
        }
    }

    // Seven digits also covers local landlines while leaving six-digit PIN
    // codes intact. Accept country codes, brackets and grouped number formats.
    let mut clean = String::new();
    let mut copied = 0;
    let mut start = None;
    let mut digits = 0;
    let mut end = 0;
    let mut skip_to = 0;
    for (i, c) in text.char_indices().chain([(text.len(), '\0')]) {
        if i < skip_to {
            continue;
        }
        // Job titles can include a posting reference with long digit runs.
        if start.is_none()
            && text.as_bytes().get(i + 8) == Some(&b'-')
            && text
                .as_bytes()
                .get(i..i + 36)
                .is_some_and(|id| uuid::Uuid::try_parse_ascii(id).is_ok())
        {
            skip_to = i + 36;
            continue;
        }
        if c.is_numeric() {
            start.get_or_insert(i);
            end = i + c.len_utf8();
            digits += 1;
        } else if matches!(c, '+' | '(') {
            start.get_or_insert(i);
        } else if !c.is_whitespace() && !".-–—)/".contains(c) {
            if let Some(begin) = start.filter(|_| digits >= 7) {
                clean.push_str(&text[copied..begin]);
                clean.push_str(HIDDEN);
                copied = end;
            }
            start = None;
            digits = 0;
        }
    }
    if copied > 0 {
        clean.push_str(&text[copied..]);
        *text = clean;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn removes_contacts_from_jobs_and_nested_profile_text() {
        let mut data = json!({
            "jobPost": {
                "title":"Electrician +91 (98470) 12345",
                "businessDescription":"Email hiring+jobs@company.co.in. Call 0484-1234567.",
                "businessLocation":"Kollam 691001"
            },
            "applicant":{"fullName":"Zoë <zoe@example.org>"},
            "sharedProfile":{
                "skills":["Wiring","123.456.7890"],
                "preferredLocations":[{"label":"Kochi / 98765 43210"}]
            }
        });
        redact_job(&mut data);
        assert_eq!(data["jobPost"]["title"], "Electrician [contact hidden]");
        assert_eq!(
            data["jobPost"]["businessDescription"],
            "Email [contact hidden]. Call [contact hidden]."
        );
        assert_eq!(data["jobPost"]["businessLocation"], "Kollam 691001");
        assert_eq!(data["applicant"]["fullName"], "Zoë <[contact hidden]>");
        assert_eq!(data["sharedProfile"]["skills"], json!(["Wiring", HIDDEN]));
        assert_eq!(
            data["sharedProfile"]["preferredLocations"][0]["label"],
            "Kochi / [contact hidden]"
        );
    }

    #[test]
    fn keeps_structured_metadata_and_the_consented_channel() {
        let expected = json!({
            "id":"12345678-1234-1234-1234-123456789012",
            "matchedProfileId":"123456789012",
            "skillIds":["123456789012"],
            "title":"Tech-12345678-1234-1234-1234-123456789012 320",
            "createdAt":"2026-12-18T17:40:00Z",
            "availableOn":"2026-12-19",
            "salaryMax":"12345678",
            "expectedSalary":1800000,
            "businessLogoUrl":"/uploads/123456789.png",
            "applicant":{"phoneNumber":"+91 98765 43210"}
        });
        let mut data = expected.clone();
        redact_job(&mut data);
        assert_eq!(data, expected);
    }
}
