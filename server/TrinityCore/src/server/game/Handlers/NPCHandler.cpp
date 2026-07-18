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
#include "Battleground.h"
#include "BattlePetMgr.h"
#include "BattlePetPackets.h"
#include "Common.h"
#include "DB2Stores.h"
#include "Creature.h"
#include "CreatureAI.h"
#include "DatabaseEnv.h"
#include "DB2Stores.h"
#include "GameObject.h"
#include "GameObjectAI.h"
#include "GossipDef.h"
#include "Item.h"
#include "ItemPackets.h"
#include "Log.h"
#include "Map.h"
#include "NPCPackets.h"
#include "ObjectMgr.h"
#include "Pet.h"
#include "PetPackets.h"
#include "Player.h"
#include "ReputationMgr.h"
#include "ScriptedGossip.h"
#include "SpellInfo.h"
#include "Trainer.h"
#include "WorldPacket.h"
#include <algorithm>
#include <array>
#include <chrono>
#include <limits>

enum class TabardVendorType : int32
{
    Guild       = 0,
    Personal    = 1,
};

void WorldSession::HandleTabardVendorActivateOpcode(WorldPackets::NPC::TabardVendorActivate const& tabardVendorActivate)
{
    Creature* unit = GetPlayer()->GetNPCIfCanInteractWith(tabardVendorActivate.Vendor, UNIT_NPC_FLAG_TABARDDESIGNER, UNIT_NPC_FLAG_2_NONE);
    if (!unit)
    {
        TC_LOG_DEBUG("network", "WORLD: HandleTabardVendorActivateOpcode - {} not found or you can not interact with him.", tabardVendorActivate.Vendor.ToString());
        return;
    }

    TabardVendorType type = TabardVendorType(tabardVendorActivate.Type);
    if (type != TabardVendorType::Guild && type != TabardVendorType::Personal)
        return;

    // remove fake death
    if (GetPlayer()->HasUnitState(UNIT_STATE_DIED))
        GetPlayer()->RemoveAurasByType(SPELL_AURA_FEIGN_DEATH);

    SendTabardVendorActivate(tabardVendorActivate.Vendor, TabardVendorType(tabardVendorActivate.Type));
}

void WorldSession::SendTabardVendorActivate(ObjectGuid guid, TabardVendorType type)
{
    WorldPackets::NPC::NPCInteractionOpenResult npcInteraction;
    npcInteraction.Npc = guid;
    npcInteraction.InteractionType = [&]
    {
        switch (type)
        {
            case TabardVendorType::Guild:
                return PlayerInteractionType::GuildTabardVendor;
            case TabardVendorType::Personal:
                return PlayerInteractionType::PersonalTabardVendor;
            default:
                ABORT_MSG("Unsupported tabard vendor type %d", AsUnderlyingType(type));
        }
    }();
    npcInteraction.Success = true;
    SendPacket(npcInteraction.Write());
}

void WorldSession::SendShowMailBox(ObjectGuid guid)
{
    WorldPackets::NPC::NPCInteractionOpenResult npcInteraction;
    npcInteraction.Npc = guid;
    npcInteraction.InteractionType = PlayerInteractionType::MailInfo;
    npcInteraction.Success = true;
    SendPacket(npcInteraction.Write());
}

void WorldSession::HandleTrainerListOpcode(WorldPackets::NPC::Hello& packet)
{
    Creature* npc = GetPlayer()->GetNPCIfCanInteractWith(packet.Unit, UNIT_NPC_FLAG_TRAINER, UNIT_NPC_FLAG_2_NONE);
    if (!npc)
    {
        TC_LOG_DEBUG("network", "WorldSession::SendTrainerList - {} not found or you can not interact with him.", packet.Unit.ToString());
        return;
    }

    if (uint32 trainerId = npc->GetTrainerId())
        SendTrainerList(npc, trainerId);
    else
        TC_LOG_DEBUG("network", "WorldSession::SendTrainerList - Creature id {} has no trainer data.", npc->GetEntry());
}

void WorldSession::SendTrainerList(Creature* npc, uint32 trainerId)
{
    // remove fake death
    if (GetPlayer()->HasUnitState(UNIT_STATE_DIED))
        GetPlayer()->RemoveAurasByType(SPELL_AURA_FEIGN_DEATH);

    Trainer::Trainer const* trainer = sObjectMgr->GetTrainer(trainerId);
    if (!trainer)
    {
        TC_LOG_DEBUG("network", "WorldSession::SendTrainerList - trainer spells not found for trainer {} id {}", npc->GetGUID().ToString(), trainerId);
        return;
    }

    _player->PlayerTalkClass->GetInteractionData().Reset();
    _player->PlayerTalkClass->GetInteractionData().SourceGuid = npc->GetGUID();
    _player->PlayerTalkClass->GetInteractionData().TrainerId = trainerId;
    trainer->SendSpells(npc, _player, GetSessionDbLocaleIndex());
}

void WorldSession::HandleTrainerBuySpellOpcode(WorldPackets::NPC::TrainerBuySpell& packet)
{
    TC_LOG_DEBUG("network", "WORLD: Received CMSG_TRAINER_BUY_SPELL {}, learn spell id is: {}", packet.TrainerGUID.ToString(), packet.SpellID);

    Creature* npc = GetPlayer()->GetNPCIfCanInteractWith(packet.TrainerGUID, UNIT_NPC_FLAG_TRAINER, UNIT_NPC_FLAG_2_NONE);
    if (!npc)
    {
        TC_LOG_DEBUG("network", "WORLD: HandleTrainerBuySpellOpcode - {} not found or you can not interact with him.", packet.TrainerGUID.ToString());
        return;
    }

    // remove fake death
    if (GetPlayer()->HasUnitState(UNIT_STATE_DIED))
        GetPlayer()->RemoveAurasByType(SPELL_AURA_FEIGN_DEATH);

    if (_player->PlayerTalkClass->GetInteractionData().SourceGuid != packet.TrainerGUID)
        return;

    if (_player->PlayerTalkClass->GetInteractionData().TrainerId != uint32(packet.TrainerID))
        return;

    Trainer::Trainer const* trainer = sObjectMgr->GetTrainer(packet.TrainerID);
    if (!trainer)
        return;

    trainer->TeachSpell(npc, _player, packet.SpellID);
}

void WorldSession::HandleGossipHelloOpcode(WorldPackets::NPC::Hello& packet)
{
    Creature* unit = GetPlayer()->GetNPCIfCanInteractWith(packet.Unit, UNIT_NPC_FLAG_GOSSIP, UNIT_NPC_FLAG_2_NONE);
    if (!unit)
    {
        TC_LOG_DEBUG("network", "WORLD: HandleGossipHelloOpcode - {} not found or you can not interact with him.", packet.Unit.ToString());
        return;
    }

    // set faction visible if needed
    if (FactionTemplateEntry const* factionTemplateEntry = sFactionTemplateStore.LookupEntry(unit->GetFaction()))
        _player->GetReputationMgr().SetVisible(factionTemplateEntry);

    GetPlayer()->RemoveAurasWithInterruptFlags(SpellAuraInterruptFlags::Interacting);

    // Stop the npc if moving
    if (uint32 pause = unit->GetMovementTemplate().GetInteractionPauseTimer())
        unit->PauseMovement(pause);
    unit->SetHomePosition(unit->GetPosition());

    if (unit->IsAreaSpiritHealer())
    {
        _player->SetAreaSpiritHealer(unit);
        _player->SendAreaSpiritHealerTime(unit);
    }

    _player->PlayerTalkClass->ClearMenus();
    if (!unit->AI()->OnGossipHello(_player))
    {
//        _player->TalkedToCreature(unit->GetEntry(), unit->GetGUID());
        _player->PrepareGossipMenu(unit, _player->GetGossipMenuForSource(unit), true);

        if (unit->GetEntry() == 63596)
            AddGossipItemFor(_player, GossipOptionNpc::None, "Begin test pet battle.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 100);

        _player->SendPreparedGossip(unit);
    }
}

void WorldSession::HandleGossipSelectOptionOpcode(WorldPackets::NPC::GossipSelectOption& packet)
{
    GossipMenuItem const* gossipMenuItem = _player->PlayerTalkClass->GetGossipMenu().GetItem(packet.GossipOptionID);
    if (!gossipMenuItem)
        return;

    // Prevent cheating on C++ scripted menus
    if (_player->PlayerTalkClass->GetInteractionData().SourceGuid != packet.GossipUnit)
        return;

    Creature* unit = nullptr;
    GameObject* go = nullptr;
    if (packet.GossipUnit.IsCreatureOrVehicle())
    {
        unit = GetPlayer()->GetNPCIfCanInteractWith(packet.GossipUnit, UNIT_NPC_FLAG_GOSSIP, UNIT_NPC_FLAG_2_NONE);
        if (!unit)
        {
            TC_LOG_DEBUG("network", "WORLD: HandleGossipSelectOptionOpcode - {} not found or you can't interact with him.", packet.GossipUnit.ToString());
            return;
        }
    }
    else if (packet.GossipUnit.IsGameObject())
    {
        go = _player->GetGameObjectIfCanInteractWith(packet.GossipUnit);
        if (!go)
        {
            TC_LOG_DEBUG("network", "WORLD: HandleGossipSelectOptionOpcode - {} not found or you can't interact with it.", packet.GossipUnit.ToString());
            return;
        }
    }
    else
    {

        TC_LOG_DEBUG("network", "WORLD: HandleGossipSelectOptionOpcode - unsupported {}.", packet.GossipUnit.ToString());
        return;
    }

    if (unit && unit->GetEntry() == 63596 &&
        gossipMenuItem->Sender == GOSSIP_SENDER_MAIN &&
        gossipMenuItem->Action == GOSSIP_ACTION_INFO_DEF + 100)
    {
        TC_LOG_INFO("server.loading",
            "Pet battle test selected: player={}, playerGuid={}, AudreyGuid={}, spawnId={}",
            _player->GetName(),
            _player->GetGUID().ToString(),
            unit->GetGUID().ToString(),
            unit->GetSpawnId());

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

            _player->PlayerTalkClass->SendCloseGossip();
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

            _player->PlayerTalkClass->SendCloseGossip();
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

            _player->PlayerTalkClass->SendCloseGossip();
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

        float const battleFacing = _player->GetOrientation();
        float const axisX = std::cos(battleFacing);
        float const axisY = std::sin(battleFacing);

        float const centerDistance = 6.0f;
        float const participantHalfSpacing = 4.0f;

        Position battleOrigin(
            _player->GetPositionX() + axisX * centerDistance,
            _player->GetPositionY() + axisY * centerDistance,
            _player->GetPositionZ(),
            battleFacing);

        Position playerBattlePosition(
            battleOrigin.GetPositionX() - axisX * participantHalfSpacing,
            battleOrigin.GetPositionY() - axisY * participantHalfSpacing,
            battleOrigin.GetPositionZ());

        Position opponentBattlePosition(
            battleOrigin.GetPositionX() + axisX * participantHalfSpacing,
            battleOrigin.GetPositionY() + axisY * participantHalfSpacing,
            battleOrigin.GetPositionZ());

        WorldPackets::BattlePet::PetBattleFinalizeLocation finalizeLocation;
        finalizeLocation.Location.LocationResult = 0;
        finalizeLocation.Location.BattleOrigin = battleOrigin;
        finalizeLocation.Location.PlayerPositions[0] = playerBattlePosition;
        finalizeLocation.Location.PlayerPositions[1] = opponentBattlePosition;

        SendPacket(finalizeLocation.Write());

        TC_LOG_INFO("server.loading",
            "Pet battle test finalize location sent: player={}, playerWorld=({},{},{},{}), opponentWorld=({},{},{},{}), origin=({},{},{},{}), playerBattle=({},{},{}), opponentBattle=({},{},{}), centerDistance={}, halfSpacing={}",
            _player->GetGUID().ToString(),
            _player->GetPositionX(),
            _player->GetPositionY(),
            _player->GetPositionZ(),
            _player->GetOrientation(),
            unit->GetPositionX(),
            unit->GetPositionY(),
            unit->GetPositionZ(),
            unit->GetOrientation(),
            battleOrigin.GetPositionX(),
            battleOrigin.GetPositionY(),
            battleOrigin.GetPositionZ(),
            battleOrigin.GetOrientation(),
            playerBattlePosition.GetPositionX(),
            playerBattlePosition.GetPositionY(),
            playerBattlePosition.GetPositionZ(),
            opponentBattlePosition.GetPositionX(),
            opponentBattlePosition.GetPositionY(),
            opponentBattlePosition.GetPositionZ(),
            centerDistance,
            participantHalfSpacing);

        WorldPackets::BattlePet::PetBattleInitialUpdate initialUpdate;

        initialUpdate.MsgData.InitialWildPetGUID = unit->GetGUID();
        initialUpdate.MsgData.NpcCreatureID = unit->GetEntry();
        initialUpdate.MsgData.NpcDisplayID = unit->GetDisplayId();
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

        _player->PlayerTalkClass->SendCloseGossip();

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
            opponentCombatStates[0]);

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
            _player->GetGUID().ToString());

        return;
    }

    // remove fake death
    if (GetPlayer()->HasUnitState(UNIT_STATE_DIED))
        GetPlayer()->RemoveAurasByType(SPELL_AURA_FEIGN_DEATH);

    if ((unit && unit->GetScriptId() != unit->LastUsedScriptID) || (go && go->GetScriptId() != go->LastUsedScriptID))
    {
        TC_LOG_DEBUG("network", "WORLD: HandleGossipSelectOptionOpcode - Script reloaded while in use, ignoring and set new scipt id");
        if (unit)
            unit->LastUsedScriptID = unit->GetScriptId();

        if (go)
            go->LastUsedScriptID = go->GetScriptId();
        _player->PlayerTalkClass->SendCloseGossip();
        return;
    }

    if (!packet.PromotionCode.empty())
    {
        if (unit)
        {
            if (!unit->AI()->OnGossipSelectCode(_player, packet.GossipID, gossipMenuItem->OrderIndex, packet.PromotionCode.c_str()))
                _player->OnGossipSelect(unit, packet.GossipOptionID, packet.GossipID);
        }
        else
        {
            if (!go->AI()->OnGossipSelectCode(_player, packet.GossipID, gossipMenuItem->OrderIndex, packet.PromotionCode.c_str()))
                _player->OnGossipSelect(go, packet.GossipOptionID, packet.GossipID);
        }
    }
    else
    {
        if (unit)
        {
            if (!unit->AI()->OnGossipSelect(_player, packet.GossipID, gossipMenuItem->OrderIndex))
                _player->OnGossipSelect(unit, packet.GossipOptionID, packet.GossipID);
        }
        else
        {
            if (!go->AI()->OnGossipSelect(_player, packet.GossipID, gossipMenuItem->OrderIndex))
                _player->OnGossipSelect(go, packet.GossipOptionID, packet.GossipID);
        }
    }
}

void WorldSession::HandleSpiritHealerActivate(WorldPackets::NPC::SpiritHealerActivate& packet)
{
    Creature* unit = GetPlayer()->GetNPCIfCanInteractWith(packet.Healer, UNIT_NPC_FLAG_SPIRIT_HEALER, UNIT_NPC_FLAG_2_NONE);
    if (!unit)
    {
        TC_LOG_DEBUG("network", "WORLD: HandleSpiritHealerActivateOpcode - {} not found or you can not interact with him.", packet.Healer.ToString());
        return;
    }

    // remove fake death
    if (GetPlayer()->HasUnitState(UNIT_STATE_DIED))
        GetPlayer()->RemoveAurasByType(SPELL_AURA_FEIGN_DEATH);

    SendSpiritResurrect();
}

void WorldSession::SendSpiritResurrect()
{
    _player->ResurrectPlayer(0.5f, true);
    _player->DurabilityLossAll(0.25f, true);

    // get corpse nearest graveyard
    WorldSafeLocsEntry const* corpseGrave = nullptr;
    WorldLocation corpseLocation = _player->GetCorpseLocation();
    if (_player->HasCorpse())
    {
        corpseGrave = sObjectMgr->GetClosestGraveyard(corpseLocation, _player->GetTeam(), _player);
    }

    // now can spawn bones
    _player->SpawnCorpseBones();

    // teleport to nearest from corpse graveyard, if different from nearest to player ghost
    if (corpseGrave)
    {
        WorldSafeLocsEntry const* ghostGrave = sObjectMgr->GetClosestGraveyard(*_player, _player->GetTeam(), _player);

        if (corpseGrave != ghostGrave)
            _player->TeleportTo(corpseGrave->Loc);
    }
}

void WorldSession::HandleBinderActivateOpcode(WorldPackets::NPC::Hello& packet)
{
    if (!GetPlayer()->IsInWorld() || !GetPlayer()->IsAlive())
        return;

    Creature* unit = GetPlayer()->GetNPCIfCanInteractWith(packet.Unit, UNIT_NPC_FLAG_INNKEEPER, UNIT_NPC_FLAG_2_NONE);
    if (!unit)
    {
        TC_LOG_DEBUG("network", "WORLD: HandleBinderActivateOpcode - {} not found or you can not interact with him.", packet.Unit.ToString());
        return;
    }

    // remove fake death
    if (GetPlayer()->HasUnitState(UNIT_STATE_DIED))
        GetPlayer()->RemoveAurasByType(SPELL_AURA_FEIGN_DEATH);

    SendBindPoint(unit);
}

void WorldSession::SendBindPoint(Creature* npc)
{
    // prevent set homebind to instances in any case
    if (GetPlayer()->GetMap()->Instanceable())
        return;

    uint32 bindspell = 3286;

    // send spell for homebinding (3286)
    npc->CastSpell(_player, bindspell, true);

    _player->PlayerTalkClass->SendCloseGossip();
}

void WorldSession::HandleRequestStabledPets(WorldPackets::NPC::RequestStabledPets& packet)
{
    if (!CheckStableMaster(packet.StableMaster))
        return;

    // remove fake death
    if (GetPlayer()->HasUnitState(UNIT_STATE_DIED))
        GetPlayer()->RemoveAurasByType(SPELL_AURA_FEIGN_DEATH);

    // remove mounts this fix bug where getting pet from stable while mounted deletes pet.
    if (GetPlayer()->IsMounted())
        GetPlayer()->RemoveAurasByType(SPELL_AURA_MOUNTED);

    _player->SetStableMaster(packet.StableMaster);
}

void WorldSession::SendPetStableResult(StableResult result)
{
    WorldPackets::Pet::PetStableResult petStableResult;
    petStableResult.Result = AsUnderlyingType(result);
    SendPacket(petStableResult.Write());
}

void WorldSession::HandleSetPetSlot(WorldPackets::NPC::SetPetSlot& setPetSlot)
{
    if (!CheckStableMaster(setPetSlot.StableMaster) || setPetSlot.DestSlot >= PET_SAVE_LAST_STABLE_SLOT)
    {
        SendPetStableResult(StableResult::InternalError);
        return;
    }

    _player->SetPetSlot(setPetSlot.PetNumber, PetSaveMode(setPetSlot.DestSlot));
}

void WorldSession::HandleRepairItemOpcode(WorldPackets::Item::RepairItem& packet)
{
    TC_LOG_DEBUG("network", "WORLD: CMSG_REPAIR_ITEM: Npc {}, Item {}, UseGuildBank: {}",
        packet.NpcGUID.ToString(), packet.ItemGUID.ToString(), packet.UseGuildBank);

    Creature* unit = GetPlayer()->GetNPCIfCanInteractWith(packet.NpcGUID, UNIT_NPC_FLAG_REPAIR, UNIT_NPC_FLAG_2_NONE);
    if (!unit)
    {
        TC_LOG_DEBUG("network", "WORLD: HandleRepairItemOpcode - {} not found or you can not interact with him.", packet.NpcGUID.ToString());
        return;
    }

    // remove fake death
    if (GetPlayer()->HasUnitState(UNIT_STATE_DIED))
        GetPlayer()->RemoveAurasByType(SPELL_AURA_FEIGN_DEATH);

    // reputation discount
    float discountMod = _player->GetReputationPriceDiscount(unit);

    if (!packet.ItemGUID.IsEmpty())
    {
        TC_LOG_DEBUG("network", "ITEM: Repair {}, at {}", packet.ItemGUID.ToString(), packet.NpcGUID.ToString());

        Item* item = _player->GetItemByGuid(packet.ItemGUID);
        if (item)
            _player->DurabilityRepair(item->GetPos(), true, discountMod);
    }
    else
    {
        TC_LOG_DEBUG("network", "ITEM: Repair all items at {}", packet.NpcGUID.ToString());
        _player->DurabilityRepairAll(true, discountMod, packet.UseGuildBank);
    }
}
