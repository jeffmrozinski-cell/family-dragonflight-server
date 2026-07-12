-- Ticket 0004
-- Disable Exile's Reach so the Dragonflight client uses the normal
-- race/class starting-position route during character creation.
--
-- TrinityCore AuthHandler uses the disabled state of map 2175 to suppress
-- the Exile's Reach selection client-side.

DELETE FROM `disables`
WHERE `sourceType` = 2
  AND `entry` = 2175;

INSERT INTO `disables`
    (`sourceType`, `entry`, `flags`, `params_0`, `params_1`, `comment`)
VALUES
    (2, 2175, 0, '', '', 'Ticket 0004: use normal racial starting experience');
