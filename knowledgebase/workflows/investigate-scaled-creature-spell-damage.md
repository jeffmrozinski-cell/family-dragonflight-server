# Investigate Scaled-Creature Spell Damage

## Purpose

Use this workflow when a creature-cast spell produces damage appropriate for a much higher-level creature than the player receiving it.

This is especially relevant for scalable creatures whose stored server level is the maximum level of a content-tuning range.

## Symptoms

Typical signs include:

- a low-level player receives unexpectedly large spell damage;
- the caster is an invisible trigger, bunny, stalker, or helper creature;
- ordinary melee damage scales correctly, but a particular spell does not;
- the creature's stored level appears much higher than the target's level;
- the spell uses expected-stat scaling.

## Investigation Process

### 1. Identify the exact runtime source

Do not assume that a nearby aura, visual, or combat-log name is the damaging spell.

Add temporary diagnostics at the narrowest shared point that still has:

- spell ID;
- caster GUID and creature entry;
- target level and maximum health;
- calculated damage;
- map, zone, area, and position.

For environmental spell damage, the relevant path is:

    Spell::HandleEffects()
    -> Spell::CalculateDamage()
    -> Spell::EffectEnvironmentalDMG()
    -> Player::EnvironmentalDamage()

The environmental combat-log packet does not retain the originating spell ID.

### 2. Inspect creature scripting and spell relationships

Check:

- `creature_template`;
- `creature_template_difficulty`;
- `creature_template_addon`;
- `creature_addon`;
- `smart_scripts`;
- `conditions`;
- client DB2 spell data;
- server-side spell overrides.

A persistent aura may trigger a separate damage spell.

### 3. Capture the calculation inputs

Useful fields include:

- effect base points;
- expected-stat type;
- scaling class;
- coefficient;
- configured variance;
- applied variance;
- caster stored level;
- target level;
- content-tuning ID.

### 4. Distinguish stored level from effective target-relative level

Scalable creatures are commonly stored at the maximum level of their content-tuning range. That is not automatically a defect.

TrinityCore provides:

    Creature::GetLevelForTarget(target)

This returns the creature's effective level against a particular target.

Normal creature combat paths compensate for scalable creatures through target-relative scaling. A spell calculation that directly uses `caster->GetLevel()` can bypass that compensation.

### 5. Fix the shared calculation only when evidence supports it

For expected-stat spell effects, unit casters with an available target should use their effective target-relative level:

    Unit const* casterUnit = caster->ToUnit();
    level = target ? casterUnit->GetLevelForTarget(target) : casterUnit->GetLevel();

This preserves behavior for:

- casts without a target;
- players;
- non-scalable creatures;
- spells explicitly configured to use the target's level.

Avoid globally reducing environmental damage or hard-coding a spell-specific amount when the actual defect is missing scalable-creature level adaptation.

## Northshire Vineyard Fire Example

The Northshire fire bug followed this chain:

    Creature 42940 - Northshire Vineyards Fire Trigger
    -> aura 80175 - Vineyard Fire
    -> damage spell 80187
    -> SPELL_EFFECT_ENVIRONMENTAL_DAMAGE

The trigger used content-tuning ID `73` and had a stored level of `30`.

Before the fix:

    target level: 1
    target maximum health: 176
    calculated base damage: 335
    configured variance: +/-17.5%
    observed hit: 361

The expected-stat spell calculation used the trigger's stored level instead of its effective level against the level-one player.

After changing the calculation to use `GetLevelForTarget(target)`, the same fire produced a 15-damage hit.

## Finalization Checklist

- Remove temporary diagnostic logging.
- Build and deploy a clean worldserver.
- Confirm the affected spell remains hazardous but nonlethal.
- Confirm the related quest interaction and credit still work.
- Confirm the corrected amount appears in the combat log.
- Check at least two unrelated environmental-damage paths.
- Commit the fix and documentation.
- Update and close the associated GitHub issue.