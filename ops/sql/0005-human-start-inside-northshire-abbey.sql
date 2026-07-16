-- AC-01: Human characters start inside Northshire Abbey.
-- Captured from the intended in-game opening location.
--
-- Only the normal human starting position is changed.
-- Non-human races and Exile's Reach/NPE positions remain untouched.

UPDATE `playercreateinfo`
SET
    `map` = 0,
    `position_x` = -8902.78,
    `position_y` = -161.861,
    `position_z` = 81.9394,
    `orientation` = 5.12245
WHERE `race` = 1;
