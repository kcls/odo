# Org unit types

Every org unit has a type (`org.unit_type`). A type says what kind of
place or grouping its units are, and applications decide by what it says,
never by its label: each installation names and adds types as it likes.

## What a type says

| Field | Values | Meaning |
|---|---|---|
| `presence` | `building` | A fixed place people go into: a whole building, or a space within one. |
| | `device` | Unattended self-service: lockers, kiosks, book drops. |
| | `mobile` | A vehicle or service that moves between stops, such as a bookmobile. |
| | `online` | A service delivered remotely: web, chat, phone. |
| | `grouping` | A node in the tree with no presence of its own, such as a region. |
| `operator` | `library`, `partner` | Who runs the service. Not who owns the building: many library-run places are in someone else's. |
| `parent` | a type, or none | The type a unit of this type usually sits under. Advisory only: nothing checks a unit's place in the tree against it. |

## Library service points

A unit whose type has presence `building`, `mobile` or `online` and
operator `library` is a *library service point*: where staff work and
incidents happen. `@odo/core` exports the rule as `isLibraryServicePoint`.

It replaces the `can_have_staff` and `can_have_patrons` flags, which
017 dropped. For every type 002 seeded, either flag gave the rule's
answer.

## The seeded types

`002_odo_seed` and `017_unit_type_presence_operator` seed these, with
uuids `5eed0000-0000-4000-a000-0000000001NN`:

| Type | Usual parent | presence | operator | NN |
|---|---|---|---|---|
| Root | – | grouping | library | 01 |
| Region | Root | grouping | library | 02 |
| Branch | Region | building | library | 03 |
| Locker | Branch | device | library | 04 |
| Division | Root | grouping | library | 05 |
| Administrative | Division | building | library | 06 |
| Mobile | Division | mobile | library | 07 |
| Online | Division | online | library | 08 |
| Partner site | Region | building | partner | 09 |

A Region is geographic; a Division groups what is not, such as offices
and services that cover the whole system.

## Depth 1 is the region

Applications take a unit's region from its position, not its type: the
root is depth 0 and its children, regions and divisions alike, depth 1.
So a unit belongs under a region or a division, not directly under the
root, or it becomes a region of its own to those applications.

## Not org units

Places the library only visits or holds events at (schools, partner
venues, a park for a program) are not org units. As units they would show
up in every application's location pickers; an application that needs
them keeps its own list.
