/*
 * This file is part of the TrinityCore Project. See AUTHORS file for Copyright information
 *
 * This program is free software; you can redistribute it and/or modify it
 * under the terms of the GNU General Public License as published by the
 * Free Software Foundation; either version 2 of the License, or (at your
 * option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 * FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
 * more details.
 *
 * You should have received a copy of the GNU General Public License along
 * with this program. If not, see <http://www.gnu.org/licenses/>.
 */

#include "WorldSession.h"
#include "BattlePetMgr.h"
#include "BattlePetPackets.h"
#include "ObjectAccessor.h"
#include "Player.h"
#include "Random.h"
#include "TemporarySummon.h"

void WorldSession::HandleBattlePetRequestJournal(WorldPackets::BattlePet::BattlePetRequestJournal& /*battlePetRequestJournal*/)
{
    GetBattlePetMgr()->SendJournal();
}

void WorldSession::HandleBattlePetRequestJournalLock(WorldPackets::BattlePet::BattlePetRequestJournalLock& /*battlePetRequestJournalLock*/)
{
    GetBattlePetMgr()->SendJournalLockStatus();

    if (GetBattlePetMgr()->HasJournalLock())
        GetBattlePetMgr()->SendJournal();
}

void WorldSession::HandleBattlePetSetBattleSlot(WorldPackets::BattlePet::BattlePetSetBattleSlot& battlePetSetBattleSlot)
{
    if (BattlePets::BattlePet* pet = GetBattlePetMgr()->GetPet(battlePetSetBattleSlot.PetGuid))
        if (WorldPackets::BattlePet::BattlePetSlot* slot = GetBattlePetMgr()->GetSlot(BattlePets::BattlePetSlot(battlePetSetBattleSlot.Slot)))
            slot->Pet = pet->PacketInfo;
}

void WorldSession::HandleBattlePetModifyName(WorldPackets::BattlePet::BattlePetModifyName& battlePetModifyName)
{
    GetBattlePetMgr()->ModifyName(battlePetModifyName.PetGuid, battlePetModifyName.Name, std::move(battlePetModifyName.DeclinedNames));
}

void WorldSession::HandleQueryBattlePetName(WorldPackets::BattlePet::QueryBattlePetName& queryBattlePetName)
{
    WorldPackets::BattlePet::QueryBattlePetNameResponse response;
    response.BattlePetID = queryBattlePetName.BattlePetID;

    Creature* summonedBattlePet = ObjectAccessor::GetCreatureOrPetOrVehicle(*_player, queryBattlePetName.UnitGUID);
    if (!summonedBattlePet || !summonedBattlePet->IsSummon())
    {
        SendPacket(response.Write());
        return;
    }

    response.CreatureID = summonedBattlePet->GetEntry();
    response.Timestamp = summonedBattlePet->GetBattlePetCompanionNameTimestamp();

    Unit* petOwner = summonedBattlePet->ToTempSummon()->GetSummonerUnit();
    if (!petOwner->IsPlayer())
    {
        SendPacket(response.Write());
        return;
    }

    BattlePets::BattlePet const* battlePet = petOwner->ToPlayer()->GetSession()->GetBattlePetMgr()->GetPet(queryBattlePetName.BattlePetID);
    if (!battlePet)
    {
        SendPacket(response.Write());
        return;
    }

    response.Name = battlePet->PacketInfo.Name;
    if (battlePet->DeclinedName)
    {
        response.HasDeclined = true;
        response.DeclinedNames = *battlePet->DeclinedName;
    }

    response.Allow = !response.Name.empty();

    SendPacket(response.Write());
}

void WorldSession::HandleBattlePetDeletePet(WorldPackets::BattlePet::BattlePetDeletePet& battlePetDeletePet)
{
    GetBattlePetMgr()->RemovePet(battlePetDeletePet.PetGuid);
}

void WorldSession::HandleBattlePetSetFlags(WorldPackets::BattlePet::BattlePetSetFlags& battlePetSetFlags)
{
    if (!GetBattlePetMgr()->HasJournalLock())
        return;

    if (BattlePets::BattlePet* pet = GetBattlePetMgr()->GetPet(battlePetSetFlags.PetGuid))
    {
        if (battlePetSetFlags.ControlType == BattlePets::FLAGS_CONTROL_TYPE_APPLY)
            pet->PacketInfo.Flags |= battlePetSetFlags.Flags;
        else // FLAGS_CONTROL_TYPE_REMOVE
            pet->PacketInfo.Flags &= ~battlePetSetFlags.Flags;

        if (pet->SaveInfo != BattlePets::BATTLE_PET_NEW)
            pet->SaveInfo = BattlePets::BATTLE_PET_CHANGED;
    }
}

void WorldSession::HandleBattlePetClearFanfare(WorldPackets::BattlePet::BattlePetClearFanfare& battlePetClearFanfare)
{
    GetBattlePetMgr()->ClearFanfare(battlePetClearFanfare.PetGuid);
}

void WorldSession::HandleCageBattlePet(WorldPackets::BattlePet::CageBattlePet& cageBattlePet)
{
    GetBattlePetMgr()->CageBattlePet(cageBattlePet.PetGuid);
}

void WorldSession::HandleBattlePetSummon(WorldPackets::BattlePet::BattlePetSummon& battlePetSummon)
{
    if (*_player->m_activePlayerData->SummonedBattlePetGUID != battlePetSummon.PetGuid)
        GetBattlePetMgr()->SummonPet(battlePetSummon.PetGuid);
    else
        GetBattlePetMgr()->DismissPet();
}

void WorldSession::HandleBattlePetUpdateNotify(WorldPackets::BattlePet::BattlePetUpdateNotify& battlePetUpdateNotify)
{
    GetBattlePetMgr()->UpdateBattlePetData(battlePetUpdateNotify.PetGuid);
}

namespace
{
    enum class PetBattleResolvedEffectType : uint8
    {
        DirectDamage,
        ApplyPeriodicDamageAura
    };

    struct PetBattleResolvedEffect
    {
        PetBattleResolvedEffectType Type =
            PetBattleResolvedEffectType::DirectDamage;
        uint32 EffectID = 0;
        int32 OrderIndex = 0;
        int32 BaseDamage = 0;
        int32 Accuracy = 0;
        uint32 AuraAbilityID = 0;
        int32 AuraDuration = 0;
        uint32 PeriodicEffectID = 0;
        uint32 StateID = 0;
        int32 StateValue = 0;
    };

    struct PetBattleResolvedAbility
    {
        uint32 AbilityID = 0;
        uint32 TurnID = 0;
        std::vector<PetBattleResolvedEffect> Effects;
    };

    PetBattleResolvedEffect const* FindResolvedEffect(
        PetBattleResolvedAbility const& ability,
        PetBattleResolvedEffectType type)
    {
        auto const itr = std::find_if(
            ability.Effects.begin(),
            ability.Effects.end(),
            [type](PetBattleResolvedEffect const& effect)
            {
                return effect.Type == type;
            });

        return itr != ability.Effects.end() ?
            &*itr :
            nullptr;
    }

    bool ResolvePetBattleAbility(
        uint32 abilityID,
        PetBattleResolvedAbility& result,
        std::string& rejectionReason)
    {
        result = {};
        result.AbilityID = abilityID;

        std::vector<BattlePetAbilityTurnEntry const*> turns;

        for (BattlePetAbilityTurnEntry const* turn :
            sBattlePetAbilityTurnStore)
        {
            if (turn && turn->BattlePetAbilityID == abilityID)
                turns.push_back(turn);
        }

        std::sort(
            turns.begin(),
            turns.end(),
            [](BattlePetAbilityTurnEntry const* left,
               BattlePetAbilityTurnEntry const* right)
            {
                if (left->OrderIndex != right->OrderIndex)
                    return left->OrderIndex < right->OrderIndex;

                return left->ID < right->ID;
            });

        if (turns.size() != 1)
        {
            rejectionReason =
                "only one immediate turn is supported";
            return false;
        }

        BattlePetAbilityTurnEntry const* turn = turns.front();

        if (turn->TurnTypeEnum != 0 ||
            turn->EventTypeEnum != -1)
        {
            rejectionReason =
                "turn is not an immediate normal cast";
            return false;
        }

        result.TurnID = turn->ID;

        std::vector<BattlePetAbilityEffectEntry const*> effects;

        for (BattlePetAbilityEffectEntry const* effect :
            sBattlePetAbilityEffectStore)
        {
            if (effect &&
                effect->BattlePetAbilityTurnID == turn->ID)
            {
                effects.push_back(effect);
            }
        }

        std::sort(
            effects.begin(),
            effects.end(),
            [](BattlePetAbilityEffectEntry const* left,
               BattlePetAbilityEffectEntry const* right)
            {
                if (left->OrderIndex != right->OrderIndex)
                    return left->OrderIndex < right->OrderIndex;

                return left->ID < right->ID;
            });

        if (effects.empty())
        {
            rejectionReason = "ability has no effects";
            return false;
        }

        for (BattlePetAbilityEffectEntry const* effect : effects)
        {
            if (effect->BattlePetEffectPropertiesID == 24 &&
                effect->Param[2] == 0 &&
                effect->Param[0] > 0 &&
                effect->Param[1] > 0)
            {
                PetBattleResolvedEffect resolved;
                resolved.Type =
                    PetBattleResolvedEffectType::DirectDamage;
                resolved.EffectID = effect->ID;
                resolved.OrderIndex = effect->OrderIndex;
                resolved.BaseDamage = effect->Param[0];
                resolved.Accuracy = effect->Param[1];
                result.Effects.push_back(resolved);
                continue;
            }

            if (effect->BattlePetEffectPropertiesID == 54 &&
                effect->AuraBattlePetAbilityID != 0 &&
                effect->Param[0] == 1 &&
                effect->Param[1] > 0 &&
                effect->Param[2] > 0 &&
                effect->Param[3] == 0 &&
                effect->Param[4] == 0 &&
                effect->Param[5] == 0)
            {
                std::vector<BattlePetAbilityTurnEntry const*> auraTurns;

                for (BattlePetAbilityTurnEntry const* auraTurn :
                    sBattlePetAbilityTurnStore)
                {
                    if (auraTurn &&
                        auraTurn->BattlePetAbilityID ==
                            effect->AuraBattlePetAbilityID)
                    {
                        auraTurns.push_back(auraTurn);
                    }
                }

                if (auraTurns.size() != 1 ||
                    auraTurns.front()->TurnTypeEnum != 0 ||
                    auraTurns.front()->EventTypeEnum != -1)
                {
                    rejectionReason =
                        "referenced aura does not have one immediate execution turn";
                    return false;
                }

                std::vector<BattlePetAbilityEffectEntry const*> auraEffects;

                for (BattlePetAbilityEffectEntry const* auraEffect :
                    sBattlePetAbilityEffectStore)
                {
                    if (auraEffect &&
                        auraEffect->BattlePetAbilityTurnID ==
                            auraTurns.front()->ID)
                    {
                        auraEffects.push_back(auraEffect);
                    }
                }

                if (auraEffects.size() != 1)
                {
                    rejectionReason =
                        "referenced aura does not have exactly one effect";
                    return false;
                }

                BattlePetAbilityEffectEntry const* periodicEffect =
                    auraEffects.front();

                if (periodicEffect->BattlePetEffectPropertiesID != 24 ||
                    periodicEffect->Param[2] != 1 ||
                    periodicEffect->Param[0] <= 0 ||
                    periodicEffect->Param[1] <= 0)
                {
                    rejectionReason =
                        "referenced aura is not supported periodic direct damage";
                    return false;
                }

                std::vector<BattlePetAbilityStateEntry const*> auraStates;

                for (BattlePetAbilityStateEntry const* auraState :
                    sBattlePetAbilityStateStore)
                {
                    if (auraState &&
                        uint32(auraState->BattlePetAbilityID) ==
                            effect->AuraBattlePetAbilityID)
                    {
                        auraStates.push_back(auraState);
                    }
                }

                if (auraStates.size() != 1 ||
                    auraStates.front()->BattlePetStateID <= 0 ||
                    auraStates.front()->Value == 0)
                {
                    rejectionReason =
                        "referenced aura does not have one supported state marker";
                    return false;
                }

                PetBattleResolvedEffect resolved;
                resolved.Type =
                    PetBattleResolvedEffectType::ApplyPeriodicDamageAura;
                resolved.EffectID = effect->ID;
                resolved.OrderIndex = effect->OrderIndex;
                resolved.AuraAbilityID =
                    effect->AuraBattlePetAbilityID;
                resolved.AuraDuration = effect->Param[2];
                resolved.PeriodicEffectID = periodicEffect->ID;
                resolved.BaseDamage = periodicEffect->Param[0];
                resolved.Accuracy = periodicEffect->Param[1];
                resolved.StateID =
                    auraStates.front()->BattlePetStateID;
                resolved.StateValue =
                    auraStates.front()->Value;
                result.Effects.push_back(resolved);
                continue;
            }

            rejectionReason =
                "ability contains an unsupported effect";
            return false;
        }

        if (!FindResolvedEffect(
                result,
                PetBattleResolvedEffectType::DirectDamage))
        {
            rejectionReason =
                "ability does not contain direct damage";
            return false;
        }

        return true;
    }

    struct PetBattleDamageResolution
    {
        int32 BaseDamage = 0;
        uint32 VariancePct = 100;
        int32 CritChance = 0;
        uint32 CritRoll = 0;
        bool Critical = false;
        int32 Damage = 0;
    };

    PetBattleDamageResolution ResolvePetBattleDamage(
        int32 effectBaseDamage,
        int32 rawPower,
        bool canCrit,
        int32 critChance,
        bool forceCritical = false,
        uint32 forcedVariancePct = 0,
        bool suppressNaturalCritical = false)
    {
        PetBattleDamageResolution result;

        int32 const powerPercent = rawPower * 5 / 100;
        result.BaseDamage =
            effectBaseDamage +
            (effectBaseDamage * powerPercent / 100);

        result.VariancePct =
            forcedVariancePct != 0 ?
                std::clamp<uint32>(forcedVariancePct, 90, 110) :
                urand(90, 110);

        result.CritChance =
            canCrit ?
                std::clamp<int32>(critChance, 0, 100) :
                0;
        result.CritRoll = canCrit ? urand(1, 100) : 0;
        result.Critical =
            canCrit &&
            (forceCritical ||
             (!suppressNaturalCritical &&
              result.CritRoll <= uint32(result.CritChance)));

        result.Damage =
            result.BaseDamage *
            int32(result.VariancePct) /
            100;

        if (result.Critical)
            result.Damage = result.Damage * 3 / 2;

        return result;
    }}
void WorldSession::HandlePetBattleRequestWild(
    WorldPackets::BattlePet::PetBattleRequestWild& packet)
{
    TC_LOG_ERROR("network.opcode",
        "Pet battle native wild request received: player={}, playerGuid={}, targetGuid={}, locationResult={}, origin=({},{},{},{}), playerPosition=({},{},{}), opponentPosition=({},{},{})",
        _player->GetName(),
        _player->GetGUID().ToString(),
        packet.Battle.TargetGUID.ToString(),
        packet.Battle.Location.LocationResult,
        packet.Battle.Location.BattleOrigin.Pos.GetPositionX(),
        packet.Battle.Location.BattleOrigin.Pos.GetPositionY(),
        packet.Battle.Location.BattleOrigin.Pos.GetPositionZ(),
        packet.Battle.Location.BattleOrigin.Pos.GetOrientation(),
        packet.Battle.Location.PlayerPositions[0].Pos.GetPositionX(),
        packet.Battle.Location.PlayerPositions[0].Pos.GetPositionY(),
        packet.Battle.Location.PlayerPositions[0].Pos.GetPositionZ(),
        packet.Battle.Location.PlayerPositions[1].Pos.GetPositionX(),
        packet.Battle.Location.PlayerPositions[1].Pos.GetPositionY(),
        packet.Battle.Location.PlayerPositions[1].Pos.GetPositionZ());

    PetBattleTestState& pendingState = GetPetBattleTestState();

    Creature* target = ObjectAccessor::GetCreature(
        *_player,
        packet.Battle.TargetGUID);

    TempSummon* targetSummon = target ? target->ToTempSummon() : nullptr;

    if (pendingState.Active ||
        pendingState.ProxyGuid.IsEmpty() ||
        pendingState.ProxyGuid != packet.Battle.TargetGUID ||
        !target ||
        target->GetEntry() != 7565 ||
        target->GetPrivateObjectOwner() != _player->GetGUID() ||
        !targetSummon ||
        targetSummon->GetSummonerGUID() != _player->GetGUID())
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle native wild request rejected: player={}, targetGuid={}, active={}, armedGuid={}, resolved={}, entry={}, privateOwner={}, summoner={}",
            _player->GetGUID().ToString(),
            packet.Battle.TargetGUID.ToString(),
            pendingState.Active,
            pendingState.ProxyGuid.ToString(),
            target != nullptr,
            target ? target->GetEntry() : 0,
            target ? target->GetPrivateObjectOwner().ToString() : ObjectGuid::Empty.ToString(),
            targetSummon ? targetSummon->GetSummonerGUID().ToString() : ObjectGuid::Empty.ToString());
        return;
    }

    StartPetBattleTest(
        target,
        packet.Battle.Location.BattleOrigin.Pos,
        packet.Battle.Location.PlayerPositions[0].Pos,
        packet.Battle.Location.PlayerPositions[1].Pos,
        packet.Battle.Location.LocationResult,
        true,
        target->GetGUID(),
        "PB-EXP-001");

    return;
}
void WorldSession::StartPetBattleTest(
    Creature* target,
    Position const& battleOrigin,
    Position const& playerBattlePositionInput,
    Position const& opponentBattlePosition,
    int32 locationResult,
    bool moveTarget,
    ObjectGuid proxyGuid,
    char const* experimentId)
{
    Position const originalPlayerPosition = _player->GetPosition();
    if (!target)
    {
        TC_LOG_ERROR("server.loading",
            "{} opening rejected: target is null.",
            experimentId);
        return;
    }
    WorldPackets::BattlePet::PetBattleFinalizeLocation finalizeLocation;
    finalizeLocation.Location.LocationResult = locationResult;
    finalizeLocation.Location.BattleOrigin = battleOrigin;
    finalizeLocation.Location.PlayerPositions[0] = playerBattlePositionInput;
    finalizeLocation.Location.PlayerPositions[1] = opponentBattlePosition;
    Position playerBattlePosition = playerBattlePositionInput;

    playerBattlePosition.SetOrientation(std::atan2(
        opponentBattlePosition.GetPositionY() -
            playerBattlePosition.GetPositionY(),
        opponentBattlePosition.GetPositionX() -
            playerBattlePosition.GetPositionX()));

    _player->NearTeleportTo(playerBattlePosition);
    _player->SetControlled(true, UNIT_STATE_ROOT);

    if (moveTarget)
    {
        target->NearTeleportTo(opponentBattlePosition);
        target->SetFacingToPoint(playerBattlePosition);
    }

    TC_LOG_ERROR("network.opcode",
        "{} opening placement applied: player={}, targetGuid={}, locationResult={}, moveTarget={}, playerPosition=({},{},{},{}), opponentPosition=({},{},{}), rooted=true",
        experimentId,
        _player->GetGUID().ToString(),
        target->GetGUID().ToString(),
        locationResult,
        moveTarget,
        playerBattlePosition.GetPositionX(),
        playerBattlePosition.GetPositionY(),
        playerBattlePosition.GetPositionZ(),
        playerBattlePosition.GetOrientation(),
        opponentBattlePosition.GetPositionX(),
        opponentBattlePosition.GetPositionY(),
        opponentBattlePosition.GetPositionZ());
    std::vector<WorldPackets::BattlePet::BattlePetSlot> const& slots = GetBattlePetMgr()->GetSlots();
    for (std::size_t index = 0; index < slots.size(); ++index)
    {
        WorldPackets::BattlePet::BattlePetSlot const& slot = slots[index];
        TC_LOG_INFO("server.loading",
            "Pet battle test player slot {}: locked={}, petGuid={}, species={}, creature={}, level={}, health={}/{}, breed={}, quality={}",
            index,
            slot.Locked,
            slot.Pet.Guid.ToString(),
            slot.Pet.Species,
            slot.Pet.CreatureID,
            slot.Pet.Level,
            slot.Pet.Health,
            slot.Pet.MaxHealth,
            slot.Pet.Breed,
            slot.Pet.Quality);
    }

    constexpr uint32 TestOpponentSpeciesId = 75;

    BattlePetSpeciesEntry const* opponent =
        sBattlePetSpeciesStore.LookupEntry(TestOpponentSpeciesId);

    if (!opponent)
    {
        TC_LOG_ERROR("server.loading",
            "Pet battle test opponent resolution failed for species {}.",
            TestOpponentSpeciesId);
        return;
    }

    uint32 const opponentDisplay =
        BattlePets::BattlePetMgr::SelectPetDisplay(opponent);

    TC_LOG_INFO("server.loading",
        "Pet battle test opponent resolved: species={}, creature={}, display={}, petType={}, flags={}",
        opponent->ID,
        opponent->CreatureID,
        opponentDisplay,
        opponent->PetTypeEnum,
        opponent->Flags);

    if (slots.empty() || slots[0].Locked || slots[0].Pet.Guid.IsEmpty())
    {
        TC_LOG_ERROR("server.loading",
            "Pet battle test cannot begin: slot 0 is missing, locked, or empty.");
        return;
    }

    WorldPackets::BattlePet::BattlePet const& playerPet = slots[0].Pet;

    // Stable BattlePetState.db2 state IDs used by the client protocol.
    constexpr uint32 powerStateId = 18;
    constexpr uint32 staminaStateId = 19;
    constexpr uint32 speedStateId = 20;
    constexpr uint32 critStateId = 40;
    constexpr uint32 accuracyStateId = 41;

    auto resolveAbilities = [](uint32 speciesId, uint16 level)
        -> std::array<int32, 3>
    {
        std::array<int32, 3> abilities = {};
        std::array<uint8, 3> selectedLevels =
        {
            std::numeric_limits<uint8>::max(),
            std::numeric_limits<uint8>::max(),
            std::numeric_limits<uint8>::max()
        };

        for (BattlePetSpeciesXAbilityEntry const* ability :
            sBattlePetSpeciesXAbilityStore)
        {
            if (ability->BattlePetSpeciesID != static_cast<int32>(speciesId))
                continue;

            if (ability->RequiredLevel > level ||
                ability->SlotEnum < 0 ||
                ability->SlotEnum >= static_cast<int8>(abilities.size()))
                continue;

            std::size_t const slot =
                static_cast<std::size_t>(ability->SlotEnum);

            if (ability->RequiredLevel < selectedLevels[slot])
            {
                abilities[slot] = ability->BattlePetAbilityID;
                selectedLevels[slot] = ability->RequiredLevel;
            }
        }

        return abilities;
    };

    auto calculateCombatStates =
        [](uint32 speciesId,
           uint16 breedId,
           uint8 quality,
           uint16 level)
        -> std::array<int32, 3>
    {
        std::array<float, 3> states = {};

        for (BattlePetBreedStateEntry const* breedState :
            sBattlePetBreedStateStore)
        {
            if (breedState->BattlePetBreedID != breedId)
                continue;

            if (breedState->BattlePetStateID < powerStateId ||
                breedState->BattlePetStateID > speedStateId)
                continue;

            states[breedState->BattlePetStateID - powerStateId] +=
                breedState->Value;
        }

        for (BattlePetSpeciesStateEntry const* speciesState :
            sBattlePetSpeciesStateStore)
        {
            if (speciesState->BattlePetSpeciesID != speciesId)
                continue;

            if (speciesState->BattlePetStateID < powerStateId ||
                speciesState->BattlePetStateID > speedStateId)
                continue;

            states[speciesState->BattlePetStateID - powerStateId] +=
                speciesState->Value;
        }

        float qualityMultiplier = 1.0f;

        for (BattlePetBreedQualityEntry const* qualityEntry :
            sBattlePetBreedQualityStore)
        {
            if (qualityEntry->QualityEnum == quality)
            {
                qualityMultiplier = qualityEntry->StateMultiplier;
                break;
            }
        }

        std::array<int32, 3> result = {};

        for (std::size_t index = 0; index < result.size(); ++index)
        {
            result[index] = static_cast<int32>(
                std::round(
                    states[index] *
                    qualityMultiplier *
                    std::max<uint16>(level, 1)));
        }

        return result;
    };

    std::array<int32, 3> playerAbilities =

        resolveAbilities(playerPet.Species, playerPet.Level);


    // PB-EXP-004: expose the level-10 alternate slot-0 ability

    // without changing the player's journal or permanent loadout.

    playerAbilities[0] = 110;

    playerAbilities[1] = 152;

    // PB-EXP-004 checkpoint cleanup complete.
    std::array<int32, 3> const playerCombatStates =
        calculateCombatStates(
            playerPet.Species,
            playerPet.Breed,
            playerPet.Quality,
            playerPet.Level);

    BattlePets::BattlePet opponentBattlePet;
    opponentBattlePet.PacketInfo.Species = opponent->ID;
    opponentBattlePet.PacketInfo.CreatureID = opponent->CreatureID;
    opponentBattlePet.PacketInfo.DisplayID = opponentDisplay;
    opponentBattlePet.PacketInfo.Level = std::max<uint16>(playerPet.Level, 1);
    opponentBattlePet.PacketInfo.Exp = 0;
    opponentBattlePet.PacketInfo.Flags = 0;
    opponentBattlePet.PacketInfo.Breed =
        BattlePets::BattlePetMgr::RollPetBreed(opponent->ID);

    if (!opponentBattlePet.PacketInfo.Breed)
        opponentBattlePet.PacketInfo.Breed = 3;

    opponentBattlePet.PacketInfo.Quality = AsUnderlyingType(
        BattlePets::BattlePetMgr::GetDefaultPetQuality(opponent->ID));

    opponentBattlePet.CalculateStats();
    opponentBattlePet.PacketInfo.Health =
        opponentBattlePet.PacketInfo.MaxHealth;

    if (!opponentBattlePet.PacketInfo.MaxHealth ||
        !opponentBattlePet.PacketInfo.Power ||
        !opponentBattlePet.PacketInfo.Speed)
    {
        TC_LOG_ERROR("server.loading",
            "Pet battle test opponent stat calculation failed: species={}, breed={}, quality={}, level={}, health={}, power={}, speed={}",
            opponentBattlePet.PacketInfo.Species,
            opponentBattlePet.PacketInfo.Breed,
            opponentBattlePet.PacketInfo.Quality,
            opponentBattlePet.PacketInfo.Level,
            opponentBattlePet.PacketInfo.MaxHealth,
            opponentBattlePet.PacketInfo.Power,
            opponentBattlePet.PacketInfo.Speed);
        return;
    }

    std::array<int32, 3> const opponentAbilities =
        resolveAbilities(
            opponentBattlePet.PacketInfo.Species,
            opponentBattlePet.PacketInfo.Level);

    std::array<int32, 3> const opponentCombatStates =
        calculateCombatStates(
            opponentBattlePet.PacketInfo.Species,
            opponentBattlePet.PacketInfo.Breed,
            opponentBattlePet.PacketInfo.Quality,
            opponentBattlePet.PacketInfo.Level);

    WorldPackets::BattlePet::PetBattleInitialUpdate initialUpdate;

    // PB-EXP-006 direct battle omits InitialWildPetGUID to avoid

    // a second stationary client-rendered opponent. Native battles

    // retain the real wild-pet GUID through their non-empty proxyGuid.

    initialUpdate.MsgData.InitialWildPetGUID =

        proxyGuid.IsEmpty() ? ObjectGuid::Empty : target->GetGUID();
        // PB-EXP-007 direct battle omits scene NPC model. The opponent pet
    // already carries its own creature/display metadata; populating these
    // full-update NPC fields creates a second stationary scene-only snake.
    initialUpdate.MsgData.NpcCreatureID =
        proxyGuid.IsEmpty() ? 0 : target->GetEntry();
    initialUpdate.MsgData.NpcDisplayID =
        proxyGuid.IsEmpty() ? 0 : target->GetDisplayId();
    initialUpdate.MsgData.CurRound = 0;
    initialUpdate.MsgData.WaitingForFrontPetsMaxSecs = 30;
    initialUpdate.MsgData.PvpMaxRoundTime = 0;
    initialUpdate.MsgData.ForfeitPenalty = 0;
    initialUpdate.MsgData.CurPetBattleState = 1;
    initialUpdate.MsgData.IsPVP = false;
    initialUpdate.MsgData.CanAwardXP = false;
    TC_LOG_ERROR("network.opcode",
        "{} initial wild-pet metadata: initialWildPetGuid={}, proxyGuid={}, npcCreature={}, npcDisplay={}",
        experimentId,
        initialUpdate.MsgData.InitialWildPetGUID.ToString(),
        proxyGuid.ToString(),
        initialUpdate.MsgData.NpcCreatureID,
        initialUpdate.MsgData.NpcDisplayID);

    WorldPackets::BattlePet::PetBattlePlayerUpdate& playerUpdate =
        initialUpdate.MsgData.Players[0];

    playerUpdate.CharacterID = _player->GetGUID();
    playerUpdate.TrapAbilityID = 0;
    playerUpdate.TrapStatus = 0;
    playerUpdate.RoundTimeSecs = 0;
    playerUpdate.FrontPet = 0;
    playerUpdate.InputFlags = 0x00;

    WorldPackets::BattlePet::PetBattlePetUpdate playerPetUpdate;
    playerPetUpdate.Pet = playerPet;
    playerPetUpdate.NpcTeamMemberID = 0;
    playerPetUpdate.StatusFlags = 0;
    playerPetUpdate.Slot = 0;

    for (uint8 index = 0; index < playerAbilities.size(); ++index)
    {
        if (!playerAbilities[index])
            continue;

        WorldPackets::BattlePet::PetBattleAbility ability;
        ability.AbilityID = playerAbilities[index];
        ability.CooldownRemaining = 0;
        ability.LockdownRemaining = 0;
        ability.AbilityIndex = index;
        ability.Pboid = 0;
        playerPetUpdate.Abilities.push_back(ability);
    }

    playerPetUpdate.States[powerStateId] =
        playerCombatStates[0];
    playerPetUpdate.States[staminaStateId] =
        playerCombatStates[1];
    playerPetUpdate.States[speedStateId] =
        playerCombatStates[2];
    playerPetUpdate.States[critStateId] = 5;
    // PB-EXP-008 accuracy state is a modifier; DB2 effects
    // already provide their base hit chance.
    playerPetUpdate.States[accuracyStateId] = 0;

    playerUpdate.Pets.push_back(playerPetUpdate);

    WorldPackets::BattlePet::PetBattlePlayerUpdate& opponentUpdate =
        initialUpdate.MsgData.Players[1];

    opponentUpdate.CharacterID = ObjectGuid::Empty;
    opponentUpdate.TrapAbilityID = 0;
    opponentUpdate.TrapStatus = 0;
    opponentUpdate.RoundTimeSecs = 0;
    opponentUpdate.FrontPet = 0;
    opponentUpdate.InputFlags = 0x07;

    WorldPackets::BattlePet::PetBattlePetUpdate opponentPetUpdate;
    opponentPetUpdate.Pet = opponentBattlePet.PacketInfo;
    opponentPetUpdate.Pet.Guid = ObjectGuid::Empty;
    opponentPetUpdate.NpcTeamMemberID = 0;
    opponentPetUpdate.StatusFlags = 0;
    opponentPetUpdate.Slot = 0;

    for (uint8 index = 0; index < opponentAbilities.size(); ++index)
    {
        if (!opponentAbilities[index])
            continue;

        WorldPackets::BattlePet::PetBattleAbility ability;
        ability.AbilityID = opponentAbilities[index];
        ability.CooldownRemaining = 0;
        ability.LockdownRemaining = 0;
        ability.AbilityIndex = index;
        ability.Pboid = 3;
        opponentPetUpdate.Abilities.push_back(ability);
    }

    opponentPetUpdate.States[powerStateId] =
        opponentCombatStates[0];
    opponentPetUpdate.States[staminaStateId] =
        opponentCombatStates[1];
    opponentPetUpdate.States[speedStateId] =
        opponentCombatStates[2];
    opponentPetUpdate.States[critStateId] = 5;
    opponentPetUpdate.States[accuracyStateId] = 0;

    opponentUpdate.Pets.push_back(opponentPetUpdate);

    WorldPackets::BattlePet::PetBattleRound firstRound(
        SMSG_PET_BATTLE_FIRST_ROUND);

    firstRound.MsgData.CurRound = 0;
    firstRound.MsgData.NextPetBattleState = 2;
    firstRound.MsgData.NextInputFlags[0] = 0x03;
    firstRound.MsgData.NextInputFlags[1] = 0x07;
    firstRound.MsgData.NextTrapStatus[0] = 0;
    firstRound.MsgData.NextTrapStatus[1] = 0;
    firstRound.MsgData.RoundTimeSecs[0] = 30;
    firstRound.MsgData.RoundTimeSecs[1] = 0;

    // Do not synthesize first-round effects without a known packet
    // contract. The previous guessed effects caused the client to replace
    // valid initial health with zero.
    TC_LOG_INFO("server.loading",
        "Pet battle test first round sent without synthesized effects: count={}",
        firstRound.MsgData.Effects.size());

    TC_LOG_INFO("server.loading",
        "Pet battle test opening packets: playerSpecies={}, opponentSpecies={}, playerAbilities=[{},{},{}], opponentAbilities=[{},{},{}]",
        playerPet.Species,
        opponentBattlePet.PacketInfo.Species,
        playerAbilities[0],
        playerAbilities[1],
        playerAbilities[2],
        opponentAbilities[0],
        opponentAbilities[1],
        opponentAbilities[2]);

    TC_LOG_INFO("server.loading",
        "Pet battle test core states: powerId={}, staminaId={}, speedId={}, critId={}, accuracyId={}, rawPower={}, rawStamina={}, rawSpeed={}, displayPower={}, displayHealth={}, displaySpeed={}, crit=5, accuracyModifier=0",
        powerStateId,
        staminaStateId,
        speedStateId,
        critStateId,
        accuracyStateId,
        playerCombatStates[0],
        playerCombatStates[1],
        playerCombatStates[2],
        playerPet.Power,
        playerPet.MaxHealth,
        playerPet.Speed);


    firstRound.MsgData.NextInputFlags[0] = 0x00;

    uint32 ability110TurnCount = 0;
    uint32 ability110EffectCount = 0;

    for (BattlePetAbilityTurnEntry const* turnEntry : sBattlePetAbilityTurnStore)
    {
        if (!turnEntry || turnEntry->BattlePetAbilityID != 110)
            continue;

        ++ability110TurnCount;

        TC_LOG_ERROR("network.opcode",
            "Pet battle test ability 110 DB2 turn: id={}, orderIndex={}, turnType={}, eventType={}, visualId={}",
            turnEntry->ID,
            turnEntry->OrderIndex,
            turnEntry->TurnTypeEnum,
            turnEntry->EventTypeEnum,
            turnEntry->BattlePetVisualID);

        for (BattlePetAbilityEffectEntry const* effectEntry : sBattlePetAbilityEffectStore)
        {
            if (!effectEntry ||
                effectEntry->BattlePetAbilityTurnID != turnEntry->ID)
                continue;

            ++ability110EffectCount;

            TC_LOG_ERROR("network.opcode",
                "Pet battle test ability 110 DB2 effect: id={}, turnId={}, orderIndex={}, propertyId={}, auraAbilityId={}, visualId={}, params=[{},{},{},{},{},{}]",
                effectEntry->ID,
                effectEntry->BattlePetAbilityTurnID,
                effectEntry->OrderIndex,
                effectEntry->BattlePetEffectPropertiesID,
                effectEntry->AuraBattlePetAbilityID,
                effectEntry->BattlePetVisualID,
                effectEntry->Param[0],
                effectEntry->Param[1],
                effectEntry->Param[2],
                effectEntry->Param[3],
                effectEntry->Param[4],
                effectEntry->Param[5]);
        }
    }

    TC_LOG_ERROR("network.opcode",
        "Pet battle test ability 110 DB2 summary: turns={}, effects={}",
        ability110TurnCount,
        ability110EffectCount);

    BeginPetBattleTestState(
        playerPet.Health,
        playerPet.MaxHealth,
        playerCombatStates[0],
        playerCombatStates[2],
        5,
0,
        opponentBattlePet.PacketInfo.Health,
        opponentBattlePet.PacketInfo.MaxHealth,
        opponentCombatStates[0],
        opponentCombatStates[2],
        5,
0,
        proxyGuid);

    PetBattleTestState& activeState = GetPetBattleTestState();

    activeState.PlayerRooted = true;

    activeState.RestorePlayerPosition = true;

    activeState.OriginalPlayerX =

        originalPlayerPosition.GetPositionX();

    activeState.OriginalPlayerY =

        originalPlayerPosition.GetPositionY();

    activeState.OriginalPlayerZ =

        originalPlayerPosition.GetPositionZ();

    activeState.OriginalPlayerOrientation =

        originalPlayerPosition.GetOrientation();    BeginPetBattleOpcodeTrace(60);

    // PB-EXP-005 delayed scene initialization: let the client observe the
    // relocated player and temporary target before opening the battle scene.
    auto finalizeLocationPacket =
        std::make_shared<WorldPacket>(*finalizeLocation.Write());
    auto initialUpdatePacket =
        std::make_shared<WorldPacket>(*initialUpdate.Write());
    auto firstRoundPacket =
        std::make_shared<WorldPacket>(*firstRound.Write());

    ObjectGuid const scenePlayerGuid = _player->GetGUID();

    _player->m_Events.AddEventAtOffset(
        [scenePlayerGuid,
         finalizeLocationPacket,
         initialUpdatePacket,
         firstRoundPacket]()
        {
            Player* scenePlayer =
                ObjectAccessor::FindPlayer(scenePlayerGuid);

            if (!scenePlayer ||
                !scenePlayer->IsInWorld() ||
                !scenePlayer->GetSession())
                return;

            WorldSession* sceneSession =
                scenePlayer->GetSession();

            WorldSession::PetBattleTestState const& sceneState =
                sceneSession->GetPetBattleTestState();

            if (!sceneState.Active || sceneState.Finalizing)
                return;

            sceneSession->SendPacket(finalizeLocationPacket.get());
            sceneSession->SendPacket(initialUpdatePacket.get());
            sceneSession->SendPacket(firstRoundPacket.get());
TC_LOG_ERROR("network.opcode",
                "PB-EXP-005 delayed pet battle scene packets sent: player={}, delayMs=500, order=[finalizeLocation,initialUpdate,firstRound]",
                scenePlayerGuid.ToString());
        },
        std::chrono::milliseconds(500));

    Player* battlePlayer = _player;
    battlePlayer->m_Events.AddEventAtOffset(
        [battlePlayer]()
        {
            if (!battlePlayer->IsInWorld() ||
                !battlePlayer->GetSession())
                return;

            WorldSession* battleSession = battlePlayer->GetSession();
            WorldSession::PetBattleTestState& battleState =
                battleSession->GetPetBattleTestState();

            if (!battleState.Active || battleState.Finalizing)
                return;

            battleState.ReadyForInput = true;

            WorldPackets::BattlePet::PetBattleRound replacementsMade(
                SMSG_PET_BATTLE_REPLACEMENTS_MADE);

            replacementsMade.MsgData.CurRound = battleState.Round;
            replacementsMade.MsgData.NextPetBattleState = 2;
            replacementsMade.MsgData.NextInputFlags[0] = 0x00;
            replacementsMade.MsgData.NextInputFlags[1] = 0x07;
            replacementsMade.MsgData.NextTrapStatus[0] = 0;
            replacementsMade.MsgData.NextTrapStatus[1] = 0;
            replacementsMade.MsgData.RoundTimeSecs[0] = 30;
            replacementsMade.MsgData.RoundTimeSecs[1] = 0;

            battlePlayer->GetSession()->SendPacket(
                replacementsMade.Write());

            TC_LOG_INFO("server.loading",
                "Pet battle test normal replacements-made sent: player={}, delayMs=1800, round={}, readyForInput=true, nextState=2, playerRoundTimeSecs=30",
                battlePlayer->GetGUID().ToString(),
                battleState.Round);
        },
        std::chrono::milliseconds(2300));

    TC_LOG_INFO("server.loading",
        "Pet battle test delayed scene scheduled and normal replacements-made scheduled: player={}, sceneDelayMs=500, replacementsDelayMs=2300, nextState=2, playerRoundTimeSecs=30, initialFlags=0x00, roundFlags=0x00",
        _player->GetGUID().ToString());}
void WorldSession::HandlePetBattleInput(WorldPackets::BattlePet::PetBattleInput& packet)
{
    TC_LOG_ERROR("network.opcode",
        "Pet battle test input handler: player={}, guid={}, moveType={}, newFrontPet={}, debugFlags={}, interrupted={}, ability={}, round={}, ignoreAbandonPenalty={}",
        _player->GetName(),
        _player->GetGUID().ToString(),
        packet.MoveType,
        packet.NewFrontPet,
        packet.DebugFlags,
        packet.BattleInterrupted,
        packet.AbilityID,
        packet.Round,
        packet.IgnoreAbandonPenalty);

    PetBattleTestState& state = GetPetBattleTestState();

    if (!state.Active)
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle test input ignored without active state: player={}, moveType={}, ability={}, round={}",
            _player->GetGUID().ToString(),
            packet.MoveType,
            packet.AbilityID,
            packet.Round);
        return;
    }

    auto sendInputResync = [this, &state]()
    {
        WorldPackets::BattlePet::PetBattleRound resync(
            SMSG_PET_BATTLE_REPLACEMENTS_MADE);

        resync.MsgData.CurRound = state.Round;
        resync.MsgData.NextPetBattleState = 2;
        resync.MsgData.NextInputFlags[0] = 0x00;
        resync.MsgData.NextInputFlags[1] = 0x07;
        resync.MsgData.NextTrapStatus[0] = 0;
        resync.MsgData.NextTrapStatus[1] = 0;
        resync.MsgData.RoundTimeSecs[0] = 30;
        resync.MsgData.RoundTimeSecs[1] = 0;

        SendPacket(resync.Write());

        TC_LOG_ERROR("network.opcode",
            "Pet battle test input resync sent: player={}, round={}, playerHealth={}, opponentHealth={}",
            _player->GetGUID().ToString(),
            state.Round,
            state.PlayerHealth,
            state.OpponentHealth);
    };

    if (packet.MoveType == 4)
    {
        if (state.Finalizing)
        {
            TC_LOG_ERROR("network.opcode",
                "Pet battle test final acknowledgement input received: player={}, stateRound={}, finalizing=true",
                _player->GetGUID().ToString(),
                state.Round);
        }
        else
        {
            TC_LOG_ERROR("network.opcode",
                "Pet battle test premature final acknowledgement rejected: player={}, stateRound={}, playerHealth={}, opponentHealth={}",
                _player->GetGUID().ToString(),
                state.Round,
                state.PlayerHealth,
                state.OpponentHealth);

            sendInputResync();
        }

        return;
    }

    if (!state.ReadyForInput)
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle test early input ignored before replacements-made: player={}, moveType={}, ability={}, clientRound={}, stateRound={}",
            _player->GetGUID().ToString(),
            packet.MoveType,
            packet.AbilityID,
            packet.Round,
            state.Round);
        return;
    }

    if (packet.MoveType != 1 ||
        packet.Round < 0 ||
        uint32(packet.Round) != state.Round ||
        state.Finalizing)
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle test input rejected: player={}, moveType={}, ability={}, clientRound={}, expectedRound={}, finalizing={}",
            _player->GetGUID().ToString(),
            packet.MoveType,
            packet.AbilityID,
            packet.Round,
            state.Round,
            state.Finalizing);
        return;
    }

    PetBattleResolvedAbility playerAbility;
    std::string playerAbilityRejection;

    if (!ResolvePetBattleAbility(
            packet.AbilityID,
            playerAbility,
            playerAbilityRejection))
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle ability rejected without consuming round: player={}, ability={}, round={}, reason={}",
            _player->GetGUID().ToString(),
            packet.AbilityID,
            state.Round,
            playerAbilityRejection);
        return;
    }

    PetBattleResolvedAbility opponentAbility;
    std::string opponentAbilityRejection;

    if (!ResolvePetBattleAbility(
            110,
            opponentAbility,
            opponentAbilityRejection))
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle opponent ability resolution failed: player={}, ability=110, round={}, reason={}",
            _player->GetGUID().ToString(),
            state.Round,
            opponentAbilityRejection);
        return;
    }

    PetBattleResolvedEffect const* playerDirectEffect =
        FindResolvedEffect(
            playerAbility,
            PetBattleResolvedEffectType::DirectDamage);
    PetBattleResolvedEffect const* opponentDirectEffect =
        FindResolvedEffect(
            opponentAbility,
            PetBattleResolvedEffectType::DirectDamage);
    PetBattleResolvedEffect const* playerPeriodicAuraEffect =
        FindResolvedEffect(
            playerAbility,
            PetBattleResolvedEffectType::ApplyPeriodicDamageAura);

    if (!playerDirectEffect || !opponentDirectEffect)
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle resolved effect dispatch failed: player={}, playerAbility={}, opponentAbility={}, playerDirect={}, opponentDirect={}",
            _player->GetGUID().ToString(),
            playerAbility.AbilityID,
            opponentAbility.AbilityID,
            playerDirectEffect != nullptr,
            opponentDirectEffect != nullptr);
        return;
    }

    int32 const playerHealthBefore = state.PlayerHealth;
    int32 const opponentHealthBefore = state.OpponentHealth;
    int32 poisonTickBaseDamage = 0;
    uint32 poisonVariancePct = 100;
    int32 poisonTickDamage = 0;
    int32 poisonHitChance = 0;
    uint32 poisonHitRoll = 0;
    bool poisonMissed = false;
    int32 playerDamage = 0;
    int32 opponentDamage = 0;
    int32 playerHitChance = 0;
    uint32 playerHitRoll = 0;
    bool playerMissed = false;
    int32 playerBaseDamage = 0;
    uint32 playerVariancePct = 100;
    int32 playerCritChance = 0;
    uint32 playerCritRoll = 0;
    bool playerCritical = false;
    int32 opponentBaseDamage = 0;
    uint32 opponentVariancePct = 100;
    int32 opponentCritChance = 0;
    uint32 opponentCritRoll = 0;
    bool opponentCritical = false;
    int32 opponentHitChance = 0;
    uint32 opponentHitRoll = 0;
    bool opponentMissed = false;
    bool poisonExpired = false;
    bool poisonApplied = false;

    WorldPackets::BattlePet::PetBattleRound roundResult(
        SMSG_PET_BATTLE_ROUND_RESULT);

    bool lethalRound = false;

    // PB-EXP-008 speed ordering: faster pet acts first; equal speed uses
    // an unbiased 50/50 roll. TurnInstanceID follows resolved action order.
    bool const speedsTied =
        state.PlayerRawSpeed == state.OpponentRawSpeed;
    uint32 const speedTieRoll =
        speedsTied ? urand(0, 1) : 0;
    bool const playerActsFirst =
        state.PlayerRawSpeed > state.OpponentRawSpeed ||
        (speedsTied && speedTieRoll == 0);

    uint16 nextTurnInstanceID = 1;

    auto executePlayerAction = [&]()
    {
        bool const forcedPlayerMiss =
            state.ForceNextPlayerMiss;
        bool const forcedPlayerCritical =
            state.ForceNextPlayerCritical;
        bool const forcedPlayerMaxVariance =
            state.ForceNextPlayerMaxVariance;

        if (forcedPlayerMiss)
            state.ForceNextPlayerMiss = false;

        if (forcedPlayerCritical)
            state.ForceNextPlayerCritical = false;

        if (forcedPlayerMaxVariance)
            state.ForceNextPlayerMaxVariance = false;

        // PB-EXP-010 direct accuracy resolution.
        playerHitChance = std::clamp<int32>(
            playerDirectEffect->Accuracy +
                state.PlayerAccuracy,
            0,
            100);
        playerHitRoll = urand(1, 100);
        playerMissed =
            forcedPlayerMiss ||
            playerHitRoll > uint32(playerHitChance);

        if (!playerMissed)
        {
            PetBattleDamageResolution const damage =
                ResolvePetBattleDamage(
                    playerDirectEffect->BaseDamage,
                    state.PlayerRawPower,
                    true,
                    state.PlayerCritChance,
                    forcedPlayerCritical,
                    forcedPlayerMaxVariance ? 110 : 0,
                    forcedPlayerMaxVariance);

            playerBaseDamage = damage.BaseDamage;
            playerVariancePct = damage.VariancePct;
            playerCritChance = damage.CritChance;
            playerCritRoll = damage.CritRoll;
            playerCritical = damage.Critical;
            playerDamage = damage.Damage;

            state.OpponentHealth =
                std::max<int32>(
                    0,
                    state.OpponentHealth - playerDamage);
        }

        lethalRound = state.OpponentHealth == 0;

        WorldPackets::BattlePet::PetBattleEffect playerAttack;
        playerAttack.AbilityEffectID =
            playerDirectEffect->EffectID;
        playerAttack.Flags =
            playerMissed ?
                uint16(0x0002) :
                uint16(
                    (playerCritical ? 0x0004 : 0x0000) |
                    (lethalRound ? 0x1000 : 0x0000));
        playerAttack.SourceAuraInstanceID = 0;
        playerAttack.TurnInstanceID = nextTurnInstanceID++;
        playerAttack.EffectType = 0;
        playerAttack.CasterPBOID = 0;
        playerAttack.StackDepth = 1;

        WorldPackets::BattlePet::PetBattleEffectTarget opponentTarget;
        opponentTarget.Type =
            WorldPackets::BattlePet::
                PET_BATTLE_EFFECT_TARGET_EX_PET;
        opponentTarget.Petx = 3;
        opponentTarget.Health = state.OpponentHealth;

        playerAttack.Targets.push_back(opponentTarget);
        roundResult.MsgData.Effects.push_back(playerAttack);

        if (forcedPlayerMiss)
        {
            TC_LOG_ERROR("network.opcode",
                "PB-EXP-009 forced miss emitted: player={}, ability={}, effect={}, flags=0x0002, opponentHealth={}",
                _player->GetGUID().ToString(),
                playerAbility.AbilityID,
                playerDirectEffect->EffectID,
                state.OpponentHealth);
        }

        if (forcedPlayerCritical)
        {
            TC_LOG_ERROR("network.opcode",
                "PB-EXP-012 forced critical emitted: player={}, ability={}, effect={}, missed={}, critical={}, baseDamage={}, variancePct={}, damage={}, flags=0x{:04X}, opponentHealth={}",
                _player->GetGUID().ToString(),
                playerAbility.AbilityID,
                playerDirectEffect->EffectID,
                playerMissed,
                playerCritical,
                playerBaseDamage,
                playerVariancePct,
                playerDamage,
                playerAttack.Flags,
                state.OpponentHealth);
        }

        if (forcedPlayerMaxVariance)
        {
            TC_LOG_ERROR("network.opcode",
                "PB-EXP-014 maximum variance emitted: player={}, ability={}, baseDamage={}, variancePct={}, critical={}, damage={}, opponentHealth={}",
                _player->GetGUID().ToString(),
                playerAbility.AbilityID,
                playerBaseDamage,
                playerVariancePct,
                playerCritical,
                playerDamage,
                state.OpponentHealth);
        }

        // PB-EXP-016A generic periodic-damage aura storage.
        if (!playerMissed &&
            !lethalRound &&
            playerPeriodicAuraEffect)
        {
            poisonApplied = true;

            if (state.OpponentPeriodicAura.InstanceID == 0)
            {
                state.OpponentPeriodicAura.InstanceID =
                    state.NextAuraInstanceID++;
            }

            state.OpponentPeriodicAura.AbilityID =
                playerPeriodicAuraEffect->AuraAbilityID;
            state.OpponentPeriodicAura.EffectID =
                playerPeriodicAuraEffect->PeriodicEffectID;
            state.OpponentPeriodicAura.StateID =
                playerPeriodicAuraEffect->StateID;
            state.OpponentPeriodicAura.BaseDamage =
                playerPeriodicAuraEffect->BaseDamage;
            state.OpponentPeriodicAura.Accuracy =
                playerPeriodicAuraEffect->Accuracy;
            state.OpponentPeriodicAura.RoundsRemaining =
                playerPeriodicAuraEffect->AuraDuration;
            state.OpponentPeriodicAura.CurrentRound = 0;
        }
    };
    auto executeOpponentAction = [&]()
    {
        opponentHitChance = std::clamp<int32>(
            opponentDirectEffect->Accuracy +
                state.OpponentAccuracy,
            0,
            100);
        opponentHitRoll = urand(1, 100);
        opponentMissed =
            opponentHitRoll > uint32(opponentHitChance);

        if (!opponentMissed)
        {
            PetBattleDamageResolution const damage =
                ResolvePetBattleDamage(
                    opponentDirectEffect->BaseDamage,
                    state.OpponentRawPower,
                    true,
                    state.OpponentCritChance);

            opponentBaseDamage = damage.BaseDamage;
            opponentVariancePct = damage.VariancePct;
            opponentCritChance = damage.CritChance;
            opponentCritRoll = damage.CritRoll;
            opponentCritical = damage.Critical;
            opponentDamage = damage.Damage;

            state.PlayerHealth =
                std::max<int32>(
                    0,
                    state.PlayerHealth - opponentDamage);
        }

        WorldPackets::BattlePet::PetBattleEffect opponentAttack;
        opponentAttack.AbilityEffectID =
            opponentDirectEffect->EffectID;
        opponentAttack.Flags =
            opponentMissed ?
                uint16(0x0002) :
                uint16(
                    (opponentCritical ? 0x0004 : 0x0000) |
                    (state.PlayerHealth == 0 ? 0x1000 : 0x0000));
        opponentAttack.SourceAuraInstanceID = 0;
        opponentAttack.TurnInstanceID = nextTurnInstanceID++;
        opponentAttack.EffectType = 0;
        opponentAttack.CasterPBOID = 3;
        opponentAttack.StackDepth = 1;

        WorldPackets::BattlePet::PetBattleEffectTarget playerTarget;
        playerTarget.Type =
            WorldPackets::BattlePet::
                PET_BATTLE_EFFECT_TARGET_EX_PET;
        playerTarget.Petx = 0;
        playerTarget.Health = state.PlayerHealth;

        opponentAttack.Targets.push_back(playerTarget);
        roundResult.MsgData.Effects.push_back(opponentAttack);

        lethalRound = state.PlayerHealth == 0;
    };
    if (playerActsFirst)
    {
        executePlayerAction();

        if (!lethalRound)
            executeOpponentAction();
    }
    else
    {
        executeOpponentAction();

        if (!lethalRound)
            executePlayerAction();
    }

    if (!lethalRound &&
        state.OpponentPeriodicAura.IsActive())
    {
        bool const forcedPoisonMiss =
            state.ForceNextPoisonTickMiss;
        bool const forcedPoisonMinVariance =
            state.ForceNextPoisonTickMinVariance;

        if (forcedPoisonMiss)
            state.ForceNextPoisonTickMiss = false;

        if (forcedPoisonMinVariance)
            state.ForceNextPoisonTickMinVariance = false;

        // PB-EXP-011 periodic accuracy resolution. Aura duration advances
        // on every attempted tick, including misses.
        poisonHitChance = std::clamp<int32>(
            state.OpponentPeriodicAura.Accuracy +
                state.PlayerAccuracy,
            0,
            100);
        poisonHitRoll = urand(1, 100);
        poisonMissed =
            forcedPoisonMiss ||
            poisonHitRoll > uint32(poisonHitChance);

        if (!poisonMissed)
        {
            PetBattleDamageResolution const damage =
                ResolvePetBattleDamage(
                    state.OpponentPeriodicAura.BaseDamage,
                    state.PlayerRawPower,
                    false,
                    0,
                    false,
                    forcedPoisonMinVariance ? 90 : 0);

            poisonTickBaseDamage = damage.BaseDamage;
            poisonVariancePct = damage.VariancePct;
            poisonTickDamage = damage.Damage;

            state.OpponentHealth =
                std::max<int32>(
                    0,
                    state.OpponentHealth - poisonTickDamage);
        }

        ++state.OpponentPeriodicAura.CurrentRound;
        --state.OpponentPeriodicAura.RoundsRemaining;

        WorldPackets::BattlePet::PetBattleEffect poisonTick;
        poisonTick.AbilityEffectID =
            state.OpponentPeriodicAura.EffectID;
        poisonTick.Flags =
            poisonMissed ?
                uint16(0x0002) :
                (state.OpponentHealth == 0 ?
                    uint16(0x1000) :
                    uint16(0));
        poisonTick.SourceAuraInstanceID =
            uint16(state.OpponentPeriodicAura.InstanceID);
        poisonTick.TurnInstanceID = nextTurnInstanceID++;
        poisonTick.EffectType = 0;
        poisonTick.CasterPBOID = 0;
        poisonTick.StackDepth = 1;

        WorldPackets::BattlePet::PetBattleEffectTarget tickTarget;
        tickTarget.Type =
            WorldPackets::BattlePet::
                PET_BATTLE_EFFECT_TARGET_EX_PET;
        tickTarget.Petx = 3;
        tickTarget.Health = state.OpponentHealth;

        poisonTick.Targets.push_back(tickTarget);
        roundResult.MsgData.Effects.push_back(poisonTick);

        TC_LOG_ERROR("network.opcode",
            "Pet battle PB-EXP-015 poison tick resolved: player={}, baseAccuracy={}, accuracyModifier={}, hitChance={}, hitRoll={}, forcedMiss={}, missed={}, baseDamage={}, variancePct={}, forcedMinVariance={}, damage={}, opponentHealth={}, auraInstance={}, roundsRemaining={}, currentRound={}",
            _player->GetGUID().ToString(),
            state.OpponentPeriodicAura.Accuracy,
            state.PlayerAccuracy,
            poisonHitChance,
            poisonHitRoll,
            forcedPoisonMiss,
            poisonMissed,
            poisonTickBaseDamage,
            poisonVariancePct,
            forcedPoisonMinVariance,
            poisonTickDamage,
            state.OpponentHealth,
            state.OpponentPeriodicAura.InstanceID,
            state.OpponentPeriodicAura.RoundsRemaining,
            state.OpponentPeriodicAura.CurrentRound);

        if (forcedPoisonMinVariance)
        {
            TC_LOG_ERROR("network.opcode",
                "PB-EXP-015 minimum poison variance emitted: player={}, baseDamage={}, variancePct={}, missed={}, damage={}, opponentHealth={}",
                _player->GetGUID().ToString(),
                poisonTickBaseDamage,
                poisonVariancePct,
                poisonMissed,
                poisonTickDamage,
                state.OpponentHealth);
        }

        poisonExpired =
            state.OpponentPeriodicAura.RoundsRemaining == 0;

        if (poisonExpired && state.OpponentHealth > 0)
            state.OpponentPeriodicAura.Clear();
    }
    // PB-EXP-008 player defeat lifecycle: either active pet reaching zero
    // ends this one-pet test battle.
    bool const playerDefeated = state.PlayerHealth == 0;
    bool const opponentDefeated = state.OpponentHealth == 0;
    lethalRound = playerDefeated || opponentDefeated;
    ++state.Round;

    roundResult.MsgData.CurRound = state.Round;
    roundResult.MsgData.NextPetBattleState =
        lethalRound ? 3 : 2;
    roundResult.MsgData.NextInputFlags[0] =
        lethalRound ? 0x07 : 0x00;
    roundResult.MsgData.NextInputFlags[1] = 0x07;
    roundResult.MsgData.NextTrapStatus[0] = 0;
    roundResult.MsgData.NextTrapStatus[1] = 0;
    roundResult.MsgData.RoundTimeSecs[0] =
        lethalRound ? 0 : 30;
    roundResult.MsgData.RoundTimeSecs[1] = 0;

    if (lethalRound)
    {
        state.Finalizing = true;

        uint8 const defeatedPetX = playerDefeated ? 0 : 3;
        int8 const winningCasterPboid = playerDefeated ? 3 : 0;

        WorldPackets::BattlePet::PetBattleEffect deathState;
        deathState.AbilityEffectID = 0;
        deathState.Flags = 0;
        deathState.SourceAuraInstanceID = 0;
        deathState.TurnInstanceID = 0;
        deathState.EffectType = 6;
        deathState.CasterPBOID = winningCasterPboid;
        deathState.StackDepth = 1;

        WorldPackets::BattlePet::PetBattleEffectTarget deathTarget;
        deathTarget.Type =
            WorldPackets::BattlePet::
                PET_BATTLE_EFFECT_TARGET_EX_STATE;
        deathTarget.Petx = defeatedPetX;
        deathTarget.StateID = 1;
        deathTarget.StateValue = 1;

        deathState.Targets.push_back(deathTarget);
        roundResult.MsgData.Effects.push_back(deathState);
        roundResult.MsgData.PetXDied.push_back(defeatedPetX);
    }

    SendPacket(roundResult.Write());

    TC_LOG_ERROR("network.opcode",
        "Pet battle PB-EXP-010 accuracy-resolved round sent: player={}, clientRound={}, serverRound={}, speedsTied={}, speedTieRoll={}, playerActsFirst={}, playerSpeed={}, opponentSpeed={}, playerAbility={}, playerTurn={}, directEffect={}, directBase={}, playerBaseAccuracy={}, playerAccuracyModifier={}, playerHitChance={}, playerHitRoll={}, playerMissed={}, playerCritChance={}, playerCritRoll={}, playerCritical={}, playerBaseDamage={}, playerVariancePct={}, directDamage={}, appliesAura={}, auraApplyEffect={}, auraInstance={}, auraAbility={}, auraPeriodicEffect={}, auraBase={}, auraTickBaseDamage={}, auraVariancePct={}, auraTickDamage={}, auraRoundsRemaining={}, auraCurrentRound={}, auraApplied={}, auraExpired={}, opponentAbility={}, opponentEffect={}, opponentBaseAccuracy={}, opponentAccuracyModifier={}, opponentHitChance={}, opponentHitRoll={}, opponentMissed={}, opponentCritChance={}, opponentCritRoll={}, opponentCritical={}, opponentBaseDamage={}, opponentVariancePct={}, opponentDamage={}, playerHealthBefore={}, playerHealthAfter={}, opponentHealthBefore={}, opponentHealthAfter={}, lethal={}, finalizing={}",
        _player->GetGUID().ToString(),
        packet.Round,
        state.Round,
        speedsTied,
        speedTieRoll,
        playerActsFirst,
        state.PlayerRawSpeed,
        state.OpponentRawSpeed,
        playerAbility.AbilityID,
        playerAbility.TurnID,
        playerDirectEffect->EffectID,
        playerDirectEffect->BaseDamage,
        playerDirectEffect->Accuracy,
        state.PlayerAccuracy,
        playerHitChance,
        playerHitRoll,
        playerMissed,
        playerCritChance,
        playerCritRoll,
        playerCritical,
        playerBaseDamage,
        playerVariancePct,
        playerDamage,
        (playerPeriodicAuraEffect != nullptr),
        (playerPeriodicAuraEffect ? playerPeriodicAuraEffect->EffectID : 0),
        state.OpponentPeriodicAura.InstanceID,
        state.OpponentPeriodicAura.AbilityID,
        state.OpponentPeriodicAura.EffectID,
        state.OpponentPeriodicAura.BaseDamage,
        poisonTickBaseDamage,
        poisonVariancePct,
        poisonTickDamage,
        state.OpponentPeriodicAura.RoundsRemaining,
        state.OpponentPeriodicAura.CurrentRound,
        poisonApplied,
        poisonExpired,
        opponentAbility.AbilityID,
        opponentDirectEffect->EffectID,
        opponentDirectEffect->Accuracy,
        state.OpponentAccuracy,
        opponentHitChance,
        opponentHitRoll,
        opponentMissed,
        opponentCritChance,
        opponentCritRoll,
        opponentCritical,
        opponentBaseDamage,
        opponentVariancePct,
        opponentDamage,
        playerHealthBefore,
        state.PlayerHealth,
        opponentHealthBefore,
        state.OpponentHealth,
        lethalRound,
        state.Finalizing);

    if (!lethalRound)
        return;
    ObjectGuid const playerGuid = _player->GetGUID();
    bool const delayedPlayerWon = opponentDefeated;
    uint32 const delayedPlayerHealth = uint32(state.PlayerHealth);
    uint32 const delayedPlayerMaxHealth = uint32(state.PlayerMaxHealth);
    uint32 const delayedOpponentHealth = uint32(state.OpponentHealth);
    uint32 const delayedOpponentMaxHealth = uint32(state.OpponentMaxHealth);

    _player->m_Events.AddEventAtOffset(
        [playerGuid, delayedPlayerWon, delayedPlayerHealth, delayedPlayerMaxHealth, delayedOpponentHealth, delayedOpponentMaxHealth]()
        {
            if (Player* player = ObjectAccessor::FindPlayer(playerGuid))
            {
                WorldPackets::BattlePet::PetBattleFinalRound delayedFinalRound;
                delayedFinalRound.MsgData.Abandoned = false;
                delayedFinalRound.MsgData.PvpBattle = false;
                delayedFinalRound.MsgData.Winner[0] =
                    delayedPlayerWon;
                delayedFinalRound.MsgData.Winner[1] =
                    !delayedPlayerWon;
                delayedFinalRound.MsgData.NpcCreatureID[0] = 0;
                delayedFinalRound.MsgData.NpcCreatureID[1] = 63596;

                WorldPackets::BattlePet::PetBattleFinalPet delayedPlayerPet;
                delayedPlayerPet.Level = 1;
                delayedPlayerPet.Xp = 0;
                delayedPlayerPet.Health = delayedPlayerHealth;
                delayedPlayerPet.MaxHealth = delayedPlayerMaxHealth;
                delayedPlayerPet.InitialLevel = 1;
                delayedPlayerPet.Pboid = 0;
                delayedPlayerPet.SeenAction = true;
                delayedFinalRound.MsgData.Pets.push_back(delayedPlayerPet);

                WorldPackets::BattlePet::PetBattleFinalPet delayedOpponentPet;
                delayedOpponentPet.Level = 1;
                delayedOpponentPet.Xp = 0;
                delayedOpponentPet.Health = delayedOpponentHealth;
                delayedOpponentPet.MaxHealth = delayedOpponentMaxHealth;
                delayedOpponentPet.InitialLevel = 1;
                delayedOpponentPet.Pboid = 3;
                delayedOpponentPet.SeenAction = true;
                delayedFinalRound.MsgData.Pets.push_back(delayedOpponentPet);

                player->GetSession()->SendPacket(delayedFinalRound.Write());
                TC_LOG_ERROR("network.opcode",
                    "Pet battle test delayed final round sent from state: player={}, delayMs=1800, playerWon={}, playerHealth={}/{}, opponentHealth={}/{}",
                    playerGuid.ToString(),
                    delayedPlayerWon,
                    delayedPlayerHealth,
                    delayedPlayerMaxHealth,
                    delayedOpponentHealth,
                    delayedOpponentMaxHealth);
            }
        },
        std::chrono::milliseconds(1800));
}

void WorldSession::HandlePetBattleReplaceFrontPet(WorldPackets::BattlePet::PetBattleReplaceFrontPet& packet)
{
    TC_LOG_INFO("network",
        "Pet battle replace front pet: player={}, guid={}, frontPet={}",
        _player->GetName(),
        _player->GetGUID().ToString(),
        packet.FrontPet);

    if (packet.FrontPet != 0)
    {
        TC_LOG_ERROR("network",
            "Pet battle replace front pet rejected: test battle only has front pet 0, received {}.",
            packet.FrontPet);
        return;
    }

    WorldPackets::BattlePet::PetBattleRound replacementsMade(SMSG_PET_BATTLE_REPLACEMENTS_MADE);
    replacementsMade.MsgData.CurRound = 0;
    replacementsMade.MsgData.NextPetBattleState = 0;

    // The player has one living pet, so abilities are available but swapping is locked.
    replacementsMade.MsgData.NextInputFlags[0] = 0x00;

    // The temporary NPC opponent never accepts client input.
    replacementsMade.MsgData.NextInputFlags[1] = 0x07;

    replacementsMade.MsgData.NextTrapStatus[0] = 0;
    replacementsMade.MsgData.NextTrapStatus[1] = 0;
    replacementsMade.MsgData.RoundTimeSecs[0] = 0;
    replacementsMade.MsgData.RoundTimeSecs[1] = 0;

    SendPacket(replacementsMade.Write());

    TC_LOG_INFO("network",
        "Pet battle replacements-made packet sent: player={}, frontPet={}.",
        _player->GetGUID().ToString(),
        packet.FrontPet);
}

void WorldSession::HandlePetBattleFinalNotify(WorldPackets::BattlePet::PetBattleFinalNotify& /*packet*/)
{
    PetBattleTestState& state = GetPetBattleTestState();

    if (!state.Active || !state.Finalizing)
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle test premature final notify ignored: player={}, active={}, readyForInput={}, finalizing={}, round={}, playerHealth={}, opponentHealth={}",
            _player->GetGUID().ToString(),
            state.Active,
            state.ReadyForInput,
            state.Finalizing,
            state.Round,
            state.PlayerHealth,
            state.OpponentHealth);
        return;
    }

    TC_LOG_ERROR("network.opcode",
        "Pet battle test final notify accepted: player={}, round={}, sending finished",
        _player->GetGUID().ToString(),
        state.Round);

    SendPacket(WorldPackets::BattlePet::PetBattleFinished().Write());
    ClearPetBattleTestState("final_notify");
}

void WorldSession::HandlePetBattleQuitNotify(WorldPackets::BattlePet::PetBattleQuitNotify& /*packet*/)
{
    PetBattleTestState& state = GetPetBattleTestState();

    TC_LOG_INFO("network",
        "Pet battle quit notify: player={}, guid={}, active={}, readyForInput={}, finalizing={}, round={}, playerHealth={}, opponentHealth={}",
        _player->GetName(),
        _player->GetGUID().ToString(),
        state.Active,
        state.ReadyForInput,
        state.Finalizing,
        state.Round,
        state.PlayerHealth,
        state.OpponentHealth);

    if (!state.Active)
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle quit ignored without active state: player={}",
            _player->GetGUID().ToString());
        return;
    }

    if (state.Finalizing)
    {
        TC_LOG_ERROR("network.opcode",
            "Pet battle duplicate quit ignored while finalizing: player={}, round={}",
            _player->GetGUID().ToString(),
            state.Round);
        return;
    }

    state.ReadyForInput = false;
    state.Finalizing = true;

    ObjectGuid const playerGuid = _player->GetGUID();
    uint32 const delayedPlayerHealth = uint32(state.PlayerHealth);
    uint32 const delayedPlayerMaxHealth = uint32(state.PlayerMaxHealth);
    uint32 const delayedOpponentHealth = uint32(state.OpponentHealth);
    uint32 const delayedOpponentMaxHealth = uint32(state.OpponentMaxHealth);
    uint32 const delayedRound = state.Round;

    _player->m_Events.AddEventAtOffset(
        [playerGuid,
         delayedPlayerHealth,
         delayedPlayerMaxHealth,
         delayedOpponentHealth,
         delayedOpponentMaxHealth,
         delayedRound]()
        {
            Player* player = ObjectAccessor::FindPlayer(playerGuid);
            if (!player || !player->IsInWorld() || !player->GetSession())
                return;

            WorldSession* session = player->GetSession();
            WorldSession::PetBattleTestState const& currentState =
                session->GetPetBattleTestState();

            if (!currentState.Active || !currentState.Finalizing)
                return;

            WorldPackets::BattlePet::PetBattleFinalRound abandonedFinalRound;
            abandonedFinalRound.MsgData.Abandoned = true;
            abandonedFinalRound.MsgData.PvpBattle = false;
            abandonedFinalRound.MsgData.Winner[0] = false;
            abandonedFinalRound.MsgData.Winner[1] = true;
            abandonedFinalRound.MsgData.NpcCreatureID[0] = 0;
            abandonedFinalRound.MsgData.NpcCreatureID[1] = 63596;

            WorldPackets::BattlePet::PetBattleFinalPet delayedPlayerPet;
            delayedPlayerPet.Level = 1;
            delayedPlayerPet.Xp = 0;
            delayedPlayerPet.Health = delayedPlayerHealth;
            delayedPlayerPet.MaxHealth = delayedPlayerMaxHealth;
            delayedPlayerPet.InitialLevel = 1;
            delayedPlayerPet.Pboid = 0;
            delayedPlayerPet.SeenAction = true;
            abandonedFinalRound.MsgData.Pets.push_back(delayedPlayerPet);

            WorldPackets::BattlePet::PetBattleFinalPet delayedOpponentPet;
            delayedOpponentPet.Level = 1;
            delayedOpponentPet.Xp = 0;
            delayedOpponentPet.Health = delayedOpponentHealth;
            delayedOpponentPet.MaxHealth = delayedOpponentMaxHealth;
            delayedOpponentPet.InitialLevel = 1;
            delayedOpponentPet.Pboid = 3;
            delayedOpponentPet.SeenAction = true;
            abandonedFinalRound.MsgData.Pets.push_back(delayedOpponentPet);

            session->SendPacket(abandonedFinalRound.Write());

            TC_LOG_INFO("server.loading",
                "Pet battle test abandoned final round sent: player={}, delayMs=1800, round={}, playerHealth={}/{}, opponentHealth={}/{}",
                playerGuid.ToString(),
                delayedRound,
                delayedPlayerHealth,
                delayedPlayerMaxHealth,
                delayedOpponentHealth,
                delayedOpponentMaxHealth);
        },
        std::chrono::milliseconds(1800));

    TC_LOG_INFO("server.loading",
        "Pet battle test forfeit queued: player={}, delayMs=1800, round={}, playerHealth={}, opponentHealth={}, finalizing=true",
        _player->GetGUID().ToString(),
        state.Round,
        state.PlayerHealth,
        state.OpponentHealth);
}