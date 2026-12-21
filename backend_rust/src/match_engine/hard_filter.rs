#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Arrangement {
    Physical,
    Remote,
}

/// A remote offer waives the travel radius only for seekers who accept it.
pub fn arrangement(offered: &[String], accepted: &[String]) -> Option<Arrangement> {
    let mut physical = false;
    for code in offered.iter().filter(|code| accepted.contains(code)) {
        match code.as_str() {
            "REMOTE" => return Some(Arrangement::Remote),
            "ONSITE" | "HYBRID" => physical = true,
            _ => {}
        }
    }
    physical.then_some(Arrangement::Physical)
}

#[derive(Clone, Debug)]
pub struct GateInput<'a> {
    pub job_published: bool,
    pub business_verified: bool,
    pub profile_active: bool,
    pub arrangement: Option<Arrangement>,
    pub job_schedules: &'a [String],
    pub seeker_schedules: &'a [String],
    pub job_employment: String,
    pub seeker_employment: Option<String>,
    pub distance_km: Option<f64>,
    pub travel_radius_km: f64,
    pub job_position_id: Option<String>,
    pub seeker_position_ids: Option<String>,
    /// None means the position master disables this filter. An enabled
    /// posting with no selection cannot overlap with a profile.
    pub job_driving_preferences: Option<&'a [String]>,
    pub seeker_driving_preferences: &'a [String],
}

pub fn admit(gate: &GateInput<'_>) -> Result<(), &'static str> {
    if !gate.job_published {
        return Err("inactive job");
    }
    if !gate.business_verified {
        return Err("unverified business");
    }
    if !gate.profile_active {
        return Err("inactive candidate");
    }
    let arrangement = gate.arrangement.ok_or("work mode")?;
    if !gate.job_schedules.is_empty()
        && !gate.seeker_schedules.is_empty()
        && !gate
            .job_schedules
            .iter()
            .any(|code| gate.seeker_schedules.contains(code))
    {
        return Err("work schedule");
    }
    if let Some(seeker_type) = gate
        .seeker_employment
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let job_code = super::skills::normalize_employment(&gate.job_employment);
        let known = |code: &str| matches!(code, "ft" | "pt" | "intern" | "contract");
        let selected: Vec<String> = seeker_type
            .split(',')
            .map(|part| super::skills::normalize_employment(part.trim()))
            .filter(|code| known(code))
            .collect();
        if known(&job_code)
            && !selected.is_empty()
            && !selected.iter().any(|code| code == &job_code)
        {
            return Err("employment type");
        }
    }
    if let (Some(job_position), Some(seeker_positions)) = (
        gate.job_position_id
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty()),
        gate.seeker_position_ids
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty()),
    ) {
        let matches = seeker_positions
            .split(',')
            .any(|id| id.trim() == job_position);
        if !matches {
            return Err("position");
        }
    }
    if let Some(offered) = gate.job_driving_preferences {
        if !offered
            .iter()
            .any(|v| gate.seeker_driving_preferences.contains(v))
        {
            return Err("driving preferences");
        }
    }
    if arrangement == Arrangement::Physical {
        if let Some(km) = gate.distance_km {
            if km > gate.travel_radius_km {
                return Err("outside radius");
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn open() -> GateInput<'static> {
        GateInput {
            job_published: true,
            business_verified: true,
            profile_active: true,
            arrangement: Some(Arrangement::Physical),
            job_schedules: &[],
            seeker_schedules: &[],
            job_employment: "Full Time".into(),
            seeker_employment: None,
            distance_km: Some(4.0),
            travel_radius_km: 25.0,
            job_position_id: None,
            seeker_position_ids: None,
            job_driving_preferences: None,
            seeker_driving_preferences: &[],
        }
    }

    #[test]
    fn schedules_allow_any_overlap_or_no_preference() {
        let codes = ["DAY".to_owned(), "SHIFT".to_owned(), "NIGHT".to_owned()];
        let mut gate = GateInput {
            job_schedules: &codes[..2],
            seeker_schedules: &codes[1..],
            ..open()
        };
        assert!(admit(&gate).is_ok());
        gate.seeker_schedules = &codes[2..];
        assert_eq!(admit(&gate), Err("work schedule"));
        gate.job_schedules = &[];
        assert!(admit(&gate).is_ok());
        gate.seeker_schedules = &[];
        gate.job_schedules = &codes;
        assert!(admit(&gate).is_ok());
    }

    #[test]
    fn work_arrangements_require_shared_modes_and_remote_on_both_sides() {
        let codes = ["ONSITE", "HYBRID", "REMOTE"].map(str::to_owned);
        for offered in 0..8 {
            for accepted in 0..8 {
                let select = |mask: i32| {
                    codes
                        .iter()
                        .enumerate()
                        .filter(|(i, _)| mask & (1 << i) != 0)
                        .map(|(_, code)| code.clone())
                        .collect::<Vec<_>>()
                };
                let mut gate = open();
                gate.arrangement = arrangement(&select(offered), &select(accepted));
                assert_eq!(admit(&gate).is_ok(), offered & accepted != 0);
                gate.distance_km = Some(500.0);
                assert_eq!(admit(&gate).is_ok(), offered & accepted & 4 != 0);
            }
        }
    }

    #[test]
    fn configured_driving_preferences_require_any_overlap() {
        let local = ["local".to_string()];
        let long = ["long_distance".to_string()];
        let both = [local[0].clone(), long[0].clone()];
        for (offered, accepted, matched) in [
            (None, &[][..], true),
            (None, &long[..], true),
            (Some(&[][..]), &local[..], false),
            (Some(&local[..]), &[][..], false),
            (Some(&local[..]), &long[..], false),
            (Some(&long[..]), &local[..], false),
            (Some(&local[..]), &both[..], true),
            (Some(&both[..]), &long[..], true),
            (Some(&long[..]), &long[..], true),
        ] {
            let gate = GateInput {
                job_driving_preferences: offered,
                seeker_driving_preferences: accepted,
                ..open()
            };
            assert_eq!(admit(&gate).is_ok(), matched, "{gate:?}");
        }
    }

    #[test]
    fn inactive_job_and_unverified_business_are_rejected() {
        let mut gate = open();
        gate.job_published = false;
        assert_eq!(admit(&gate), Err("inactive job"));
        gate = open();
        gate.business_verified = false;
        assert_eq!(admit(&gate), Err("unverified business"));
        gate = open();
        gate.profile_active = false;
        assert_eq!(admit(&gate), Err("inactive candidate"));
    }

    #[test]
    fn employment_mismatch_is_rejected_when_both_sides_set_it() {
        let mut gate = open();
        gate.seeker_employment = Some("Part Time".into());
        assert_eq!(admit(&gate), Err("employment type"));
    }

    #[test]
    fn any_selected_employment_type_is_admitted() {
        let mut gate = open();
        gate.job_employment = "Contract".into();
        gate.seeker_employment = Some("FT,CONTRACT".into());
        assert!(admit(&gate).is_ok());
        gate.seeker_employment = Some("GIG".into());
        assert!(admit(&gate).is_ok());
    }

    #[test]
    fn onsite_outside_radius_is_rejected_remote_is_not() {
        let mut gate = open();
        gate.distance_km = Some(30.0);
        gate.travel_radius_km = 10.0;
        assert_eq!(admit(&gate), Err("outside radius"));
        gate.arrangement = Some(Arrangement::Remote);
        gate.distance_km = Some(500.0);
        assert!(admit(&gate).is_ok());
    }
}
