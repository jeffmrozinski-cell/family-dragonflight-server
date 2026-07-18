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
    struct PetBattleDirectDamageAbility
    {
        uint32 AbilityID = 0;
        uint32 TurnID = 0;
        uint32 EffectID = 0;
        uint8 TurnOrder = 0;
        uint8 EffectOrder = 0;
        int32 BaseDamage = 0;
        int32 Accuracy = 0;
        bool Periodic = false;
    };

    bool ResolvePetBattleDirectDamageAbility(
        uint32 abilityID,
        PetBattleDirectDamageAbility& result,
        std::string& rejectionReason)
    {
        std::vector<BattlePetAbilityTurnEntry const*> turns;

        for (BattlePetAbilityTurnEntry const* turn : sBattlePetAbilityTurnStore)
        {
            if (turn && turn->BattlePetAbilityID == abilityID)
                turns.push_back(turn);
        }

        if (turns.empty())
        {
            rejectionReason = "ability has no DB2 turns";
            return false;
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
            rejectionReason = "only single-turn abilities are supported";
            return false;
        }

        BattlePetAbilityTurnEntry const* turn = turns.front();

        if (turn->TurnTypeEnum != 0 || turn->EventTypeEnum != -1)
        {
            rejectionReason = "turn is not an immediate normal cast";
            return false;
        }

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

        if (effects.size() != 1)
        {
            rejectionReason =
                "only one-effect abilities are supported";
            return false;
        }

        BattlePetAbilityEffectEntry const* effect = effects.front();

        if (effect->BattlePetEffectPropertiesID != 24)
        {
            rejectionReason =
                "effect property is not supported direct damage";
            return false;
        }

        if (effect->Param[2] != 0)
        {
            rejectionReason =
                "periodic direct damage is not supported yet";
            return false;
        }

        if (effect->Param[0] <= 0)
        {
            rejectionReason =
                "direct-damage base amount is not positive";
            return false;
        }

        if (effect->Param[1] <= 0)
        {
            rejectionReason =
                "direct-damage accuracy is not positive";
            return false;
        }

        result.AbilityID = abilityID;
        result.TurnID = turn->ID;
        result.EffectID = effect->ID;
        result.TurnOrder = turn->OrderIndex;
        result.EffectOrder = effect->OrderIndex;
        result.BaseDamage = effect->Param[0];
        result.Accuracy = effect->Param[1];
        result.Periodic = effect->Param[2] != 0;
        return true;
    }

    int32 CalculatePetBattleDirectDamage(
        int32 baseDamage,
        int32 rawPower)
    {
        int32 const powerPercent = rawPower * 5 / 100;
        return baseDamage + (baseDamage * powerPercent / 100);
    }
}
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
    SendPacket(finalizeLocation.Write());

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

    std::array<int32, 3> const playerAbilities =
        resolveAbilities(playerPet.Species, playerPet.Level);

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

    initialUpdate.MsgData.InitialWildPetGUID = target->GetGUID();
    initialUpdate.MsgData.NpcCreatureID = target->GetEntry();
    initialUpdate.MsgData.NpcDisplayID = target->GetDisplayId();
    initialUpdate.MsgData.CurRound = 0;
    initialUpdate.MsgData.WaitingForFrontPetsMaxSecs = 30;
    initialUpdate.MsgData.PvpMaxRoundTime = 0;
    initialUpdate.MsgData.ForfeitPenalty = 0;
    initialUpdate.MsgData.CurPetBattleState = 1;
    initialUpdate.MsgData.IsPVP = false;
    initialUpdate.MsgData.CanAwardXP = false;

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
    playerPetUpdate.States[accuracyStateId] = 100;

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
    opponentPetUpdate.States[accuracyStateId] = 100;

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
        "Pet battle test core states: powerId={}, staminaId={}, speedId={}, critId={}, accuracyId={}, rawPower={}, rawStamina={}, rawSpeed={}, displayPower={}, displayHealth={}, displaySpeed={}, crit=5, accuracy=100",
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
        opponentBattlePet.PacketInfo.Health,
        opponentBattlePet.PacketInfo.MaxHealth,
        opponentCombatStates[0],
        proxyGuid);

    GetPetBattleTestState().PlayerRooted = true;

    BeginPetBattleOpcodeTrace(60);

    SendPacket(initialUpdate.Write());
    SendPacket(firstRound.Write());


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
        std::chrono::milliseconds(1800));

    TC_LOG_INFO("server.loading",
        "Pet battle test normal first round sent and normal replacements-made scheduled: player={}, delayMs=1800, nextState=2, playerRoundTimeSecs=30, initialFlags=0x00, roundFlags=0x00",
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

    PetBattleDirectDamageAbility playerAbility;
    std::string playerAbilityRejection;

    if (!ResolvePetBattleDirectDamageAbility(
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

    PetBattleDirectDamageAbility opponentAbility;
    std::string opponentAbilityRejection;

    if (!ResolvePetBattleDirectDamageAbility(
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

    int32 const playerHealthBefore = state.PlayerHealth;
    int32 const opponentHealthBefore = state.OpponentHealth;

    int32 const playerDamage =
        CalculatePetBattleDirectDamage(
            playerAbility.BaseDamage,
            state.PlayerRawPower);
    int32 const opponentDamage =
        CalculatePetBattleDirectDamage(
            opponentAbility.BaseDamage,
            state.OpponentRawPower);

    state.OpponentHealth =
        std::max<int32>(0, state.OpponentHealth - playerDamage);

    bool const lethalRound = state.OpponentHealth == 0;

    if (!lethalRound)
        state.PlayerHealth =
            std::max<int32>(0, state.PlayerHealth - opponentDamage);

    ++state.Round;

    WorldPackets::BattlePet::PetBattleRound roundResult(
        SMSG_PET_BATTLE_ROUND_RESULT);

    roundResult.MsgData.CurRound = state.Round;
    roundResult.MsgData.NextPetBattleState = lethalRound ? 3 : 2;
    roundResult.MsgData.NextInputFlags[0] = lethalRound ? 0x07 : 0x00;
    roundResult.MsgData.NextInputFlags[1] = 0x07;
    roundResult.MsgData.NextTrapStatus[0] = 0;
    roundResult.MsgData.NextTrapStatus[1] = 0;
    roundResult.MsgData.RoundTimeSecs[0] = lethalRound ? 0 : 30;
    roundResult.MsgData.RoundTimeSecs[1] = 0;

    WorldPackets::BattlePet::PetBattleEffect playerAttack;
    playerAttack.AbilityEffectID = playerAbility.EffectID;
    playerAttack.Flags = lethalRound ? uint16(0x1000) : uint16(0);
    playerAttack.SourceAuraInstanceID = 0;
    playerAttack.TurnInstanceID = 1;
    playerAttack.EffectType = 0;
    playerAttack.CasterPBOID = 0;
    playerAttack.StackDepth = 1;

    WorldPackets::BattlePet::PetBattleEffectTarget opponentTarget;
    opponentTarget.Type =
        WorldPackets::BattlePet::PET_BATTLE_EFFECT_TARGET_EX_PET;
    opponentTarget.Petx = 3;
    opponentTarget.Health = state.OpponentHealth;

    playerAttack.Targets.push_back(opponentTarget);
    roundResult.MsgData.Effects.push_back(playerAttack);

    if (lethalRound)
    {
        state.Finalizing = true;

        WorldPackets::BattlePet::PetBattleEffect deathState;
        deathState.AbilityEffectID = 0;
        deathState.Flags = 0;
        deathState.SourceAuraInstanceID = 0;
        deathState.TurnInstanceID = 0;
        deathState.EffectType = 6;
        deathState.CasterPBOID = 0;
        deathState.StackDepth = 1;

        WorldPackets::BattlePet::PetBattleEffectTarget deathTarget;
        deathTarget.Type =
            WorldPackets::BattlePet::PET_BATTLE_EFFECT_TARGET_EX_STATE;
        deathTarget.Petx = 3;
        deathTarget.StateID = 1;
        deathTarget.StateValue = 1;

        deathState.Targets.push_back(deathTarget);
        roundResult.MsgData.Effects.push_back(deathState);
        roundResult.MsgData.PetXDied.push_back(3);
    }
    else
    {
        WorldPackets::BattlePet::PetBattleEffect opponentAttack;
        opponentAttack.AbilityEffectID = opponentAbility.EffectID;
        opponentAttack.Flags = 0;
        opponentAttack.SourceAuraInstanceID = 0;
        opponentAttack.TurnInstanceID = 2;
        opponentAttack.EffectType = 0;
        opponentAttack.CasterPBOID = 3;
        opponentAttack.StackDepth = 1;

        WorldPackets::BattlePet::PetBattleEffectTarget playerTarget;
        playerTarget.Type =
            WorldPackets::BattlePet::PET_BATTLE_EFFECT_TARGET_EX_PET;
        playerTarget.Petx = 0;
        playerTarget.Health = state.PlayerHealth;

        opponentAttack.Targets.push_back(playerTarget);
        roundResult.MsgData.Effects.push_back(opponentAttack);
    }

    SendPacket(roundResult.Write());

    TC_LOG_ERROR("network.opcode",
        "Pet battle DB2 direct-damage round sent: player={}, clientRound={}, serverRound={}, playerAbility={}, playerTurn={}, playerEffect={}, playerProperty=24, playerBaseDamage={}, playerAccuracy={}, playerDamage={}, opponentAbility={}, opponentTurn={}, opponentEffect={}, opponentBaseDamage={}, opponentAccuracy={}, opponentDamage={}, playerHealthBefore={}, playerHealthAfter={}, opponentHealthBefore={}, opponentHealthAfter={}, lethal={}, finalizing={}",
        _player->GetGUID().ToString(),
        packet.Round,
        state.Round,
        playerAbility.AbilityID,
        playerAbility.TurnID,
        playerAbility.EffectID,
        playerAbility.BaseDamage,
        playerAbility.Accuracy,
        playerDamage,
        opponentAbility.AbilityID,
        opponentAbility.TurnID,
        opponentAbility.EffectID,
        opponentAbility.BaseDamage,
        opponentAbility.Accuracy,
        lethalRound ? 0 : opponentDamage,
        playerHealthBefore,
        state.PlayerHealth,
        opponentHealthBefore,
        state.OpponentHealth,
        lethalRound,
        state.Finalizing);

    if (!lethalRound)
        return;

    ObjectGuid const playerGuid = _player->GetGUID();
    uint32 const delayedPlayerHealth = uint32(state.PlayerHealth);
    uint32 const delayedPlayerMaxHealth = uint32(state.PlayerMaxHealth);
    uint32 const delayedOpponentMaxHealth = uint32(state.OpponentMaxHealth);

    _player->m_Events.AddEventAtOffset(
        [playerGuid, delayedPlayerHealth, delayedPlayerMaxHealth, delayedOpponentMaxHealth]()
        {
            if (Player* player = ObjectAccessor::FindPlayer(playerGuid))
            {
                WorldPackets::BattlePet::PetBattleFinalRound delayedFinalRound;
                delayedFinalRound.MsgData.Abandoned = false;
                delayedFinalRound.MsgData.PvpBattle = false;
                delayedFinalRound.MsgData.Winner[0] = true;
                delayedFinalRound.MsgData.Winner[1] = false;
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
                delayedOpponentPet.Health = 0;
                delayedOpponentPet.MaxHealth = delayedOpponentMaxHealth;
                delayedOpponentPet.InitialLevel = 1;
                delayedOpponentPet.Pboid = 3;
                delayedOpponentPet.SeenAction = true;
                delayedFinalRound.MsgData.Pets.push_back(delayedOpponentPet);

                player->GetSession()->SendPacket(delayedFinalRound.Write());

                TC_LOG_ERROR("network.opcode",
                    "Pet battle test delayed final round sent from state: player={}, delayMs=1800, playerHealth={}/{}, opponentHealth=0/{}",
                    playerGuid.ToString(),
                    delayedPlayerHealth,
                    delayedPlayerMaxHealth,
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