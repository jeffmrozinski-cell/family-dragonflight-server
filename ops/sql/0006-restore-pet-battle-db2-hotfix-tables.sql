-- Restore the hotfix tables required by the active pet-battle DB2 stores.
-- Base records remain sourced from the client DB2 files. These tables allow
-- TrinityCore hotfix queries and future server-side overrides to initialize.

CREATE TABLE IF NOT EXISTS `hotfixes`.`battle_pet_ability_effect`
(
    `ID`                          INT UNSIGNED      NOT NULL,
    `BattlePetAbilityTurnID`      SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    `OrderIndex`                  TINYINT UNSIGNED  NOT NULL DEFAULT 0,
    `BattlePetEffectPropertiesID` SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    `AuraBattlePetAbilityID`      SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    `BattlePetVisualID`           SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    `Param1`                      SMALLINT          NOT NULL DEFAULT 0,
    `Param2`                      SMALLINT          NOT NULL DEFAULT 0,
    `Param3`                      SMALLINT          NOT NULL DEFAULT 0,
    `Param4`                      SMALLINT          NOT NULL DEFAULT 0,
    `Param5`                      SMALLINT          NOT NULL DEFAULT 0,
    `Param6`                      SMALLINT          NOT NULL DEFAULT 0,
    `VerifiedBuild`               INT               NOT NULL DEFAULT 0,
    PRIMARY KEY (`ID`, `VerifiedBuild`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `hotfixes`.`battle_pet_ability_state`
(
    `ID`                       INT UNSIGNED NOT NULL,
    `BattlePetStateID`         INT          NOT NULL DEFAULT 0,
    `Value`                    INT          NOT NULL DEFAULT 0,
    `BattlePetAbilityID`       INT          NOT NULL DEFAULT 0,
    `VerifiedBuild`            INT          NOT NULL DEFAULT 0,
    PRIMARY KEY (`ID`, `VerifiedBuild`),
    KEY `idx_ability` (`BattlePetAbilityID`),
    KEY `idx_verified_build` (`VerifiedBuild`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `hotfixes`.`battle_pet_ability_turn`
(
    `ID`                    INT UNSIGNED      NOT NULL,
    `BattlePetAbilityID`    SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    `OrderIndex`            TINYINT UNSIGNED  NOT NULL DEFAULT 0,
    `TurnTypeEnum`          TINYINT           NOT NULL DEFAULT 0,
    `EventTypeEnum`         TINYINT           NOT NULL DEFAULT 0,
    `BattlePetVisualID`     SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    `VerifiedBuild`         INT               NOT NULL DEFAULT 0,
    PRIMARY KEY (`ID`, `VerifiedBuild`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `hotfixes`.`battle_pet_species_x_ability`
(
    `ID`                       INT UNSIGNED      NOT NULL,
    `BattlePetAbilityID`       SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    `RequiredLevel`            TINYINT UNSIGNED  NOT NULL DEFAULT 0,
    `SlotEnum`                 TINYINT           NOT NULL DEFAULT 0,
    `BattlePetSpeciesID`       INT               NOT NULL DEFAULT 0,
    `VerifiedBuild`            INT               NOT NULL DEFAULT 0,
    PRIMARY KEY (`ID`, `VerifiedBuild`),
    KEY `idx_species` (`BattlePetSpeciesID`),
    KEY `idx_verified_build` (`VerifiedBuild`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `hotfixes`.`battle_pet_state`
(
    `ID`                    INT UNSIGNED      NOT NULL,
    `LuaName`               VARCHAR(255)      NOT NULL DEFAULT '',
    `Flags`                 INT               NOT NULL DEFAULT 0,
    `BattlePetVisualID`     SMALLINT UNSIGNED NOT NULL DEFAULT 0,
    `VerifiedBuild`         INT               NOT NULL DEFAULT 0,
    PRIMARY KEY (`ID`, `VerifiedBuild`),
    KEY `idx_verified_build` (`VerifiedBuild`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
