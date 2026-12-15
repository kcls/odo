//! What an org unit type says about its units: how they exist and who
//! runs them. Stored as text under CHECK constraints
//! (017_unit_type_presence_operator); these are the API's view of them.

use odo_client::error::LocalError;
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;

/// How a unit of the type exists.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, ToSchema)]
#[serde(rename_all = "lowercase")]
pub enum Presence {
    /// A fixed place people go into: a whole building or a space within one.
    Building,
    /// Unattended self-service: lockers, kiosks, book drops.
    Device,
    /// A vehicle or service that moves between stops.
    Mobile,
    /// A service delivered remotely: web, chat, phone.
    Online,
    /// A node in the tree with no presence of its own.
    Grouping,
}

/// Who runs the service. Not who owns the building.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, ToSchema)]
#[serde(rename_all = "lowercase")]
pub enum Operator {
    Library,
    Partner,
}

impl Presence {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Building => "building",
            Self::Device => "device",
            Self::Mobile => "mobile",
            Self::Online => "online",
            Self::Grouping => "grouping",
        }
    }

    pub fn from_db(value: &str) -> Result<Self, LocalError> {
        match value {
            "building" => Ok(Self::Building),
            "device" => Ok(Self::Device),
            "mobile" => Ok(Self::Mobile),
            "online" => Ok(Self::Online),
            "grouping" => Ok(Self::Grouping),
            other => Err(LocalError::internal(format!(
                "org.unit_type.presence holds an unknown value: {other}"
            ))),
        }
    }
}

impl Operator {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Library => "library",
            Self::Partner => "partner",
        }
    }

    pub fn from_db(value: &str) -> Result<Self, LocalError> {
        match value {
            "library" => Ok(Self::Library),
            "partner" => Ok(Self::Partner),
            other => Err(LocalError::internal(format!(
                "org.unit_type.operator holds an unknown value: {other}"
            ))),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PRESENCES: [Presence; 5] = [
        Presence::Building,
        Presence::Device,
        Presence::Mobile,
        Presence::Online,
        Presence::Grouping,
    ];

    #[test]
    fn presence_round_trips_through_the_db_and_json() {
        for p in PRESENCES {
            assert_eq!(Presence::from_db(p.as_str()).unwrap(), p);
            assert_eq!(serde_json::to_value(p).unwrap(), p.as_str());
        }
    }

    #[test]
    fn operator_round_trips_through_the_db_and_json() {
        for o in [Operator::Library, Operator::Partner] {
            assert_eq!(Operator::from_db(o.as_str()).unwrap(), o);
            assert_eq!(serde_json::to_value(o).unwrap(), o.as_str());
        }
    }

    #[test]
    fn unknown_db_values_are_errors() {
        assert!(Presence::from_db("virtual").is_err());
        assert!(Operator::from_db("vendor").is_err());
    }
}
