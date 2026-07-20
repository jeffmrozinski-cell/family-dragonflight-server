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
        {
            AddGossipItemFor(_player, GossipOptionNpc::None, "Spawn native wild-pet test snake.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 100);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Start direct pet-battle test.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 104);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Start forced-miss pet-battle test.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 106);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Start forced-poison-tick-miss test.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 107);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Start forced-critical pet-battle test.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 108);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Start maximum-variance pet-battle test.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 109);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Start minimum-poison-variance test.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 110);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Log runtime DB2 pet abilities.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 105);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Reset pet-battle test state.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 101);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Log current pet-battle test state.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 102);
            AddGossipItemFor(_player, GossipOptionNpc::None, "Enable 60-second pet-battle packet trace.", GOSSIP_SENDER_MAIN, GOSSIP_ACTION_INFO_DEF + 103);
        }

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
        gossipMenuItem->Sender == GOSSIP_SENDER_MAIN)
    {
        switch (gossipMenuItem->Action)
        {
            case GOSSIP_ACTION_INFO_DEF + 101:
            {
                ClearPetBattleTestState("audrey_manual_reset");
                _player->PlayerTalkClass->SendCloseGossip();
                SendNotification("Pet-battle test state reset.");

                TC_LOG_INFO("server.loading",
                    "PB-EXP-CONTROL reset: player={}",
                    _player->GetGUID().ToString());
                return;
            }
            case GOSSIP_ACTION_INFO_DEF + 102:
            {
                PetBattleTestState const& state = GetPetBattleTestState();

                TC_LOG_INFO("server.loading",
                    "PB-EXP-CONTROL state: player={}, active={}, readyForInput={}, finalizing={}, rooted={}, proxyGuid={}, round={}, playerHealth={}/{}, opponentHealth={}/{}",
                    _player->GetGUID().ToString(),
                    state.Active,
                    state.ReadyForInput,
                    state.Finalizing,
                    state.PlayerRooted,
                    state.ProxyGuid.ToString(),
                    state.Round,
                    state.PlayerHealth,
                    state.PlayerMaxHealth,
                    state.OpponentHealth,
                    state.OpponentMaxHealth);

                _player->PlayerTalkClass->SendCloseGossip();
                SendNotification("Pet-battle test state written to the server log.");
                return;
            }
            case GOSSIP_ACTION_INFO_DEF + 103:
            {
                BeginPetBattleOpcodeTrace(60);
                _player->PlayerTalkClass->SendCloseGossip();
                SendNotification("Pet-battle packet trace enabled for 60 seconds.");

                TC_LOG_INFO("server.loading",
                    "PB-EXP-CONTROL trace enabled: player={}, durationSecs=60",
                    _player->GetGUID().ToString());
                return;
            }
            case GOSSIP_ACTION_INFO_DEF + 105:
            {
                TC_LOG_INFO("server.loading",
                    "PB-EXP-003 runtime DB2 inventory selected: player={}, species=75",
                    _player->GetGUID().ToString());

                std::vector<uint32> speciesAbilities;

                for (BattlePetSpeciesXAbilityEntry const* relation :
                    sBattlePetSpeciesXAbilityStore)
                {
                    if (!relation ||
                        relation->BattlePetSpeciesID != 75)
                        continue;

                    speciesAbilities.push_back(
                        relation->BattlePetAbilityID);

                    TC_LOG_INFO("server.loading",
                        "PB-EXP-003 species ability relation: relationId={}, species={}, ability={}, requiredLevel={}, slot={}",
                        relation->ID,
                        relation->BattlePetSpeciesID,
                        relation->BattlePetAbilityID,
                        relation->RequiredLevel,
                        relation->SlotEnum);
                }

                std::sort(
                    speciesAbilities.begin(),
                    speciesAbilities.end());

                speciesAbilities.erase(
                    std::unique(
                        speciesAbilities.begin(),
                        speciesAbilities.end()),
                    speciesAbilities.end());

                for (uint32 abilityID : speciesAbilities)
                {
                    BattlePetAbilityEntry const* ability =
                        sBattlePetAbilityStore.LookupEntry(abilityID);

                    TC_LOG_INFO("server.loading",
                        "PB-EXP-003 ability: id={}, found={}, petType={}, cooldown={}, visual={}, flags={}",
                        abilityID,
                        ability != nullptr,
                        ability ? ability->PetTypeEnum : 0,
                        ability ? ability->Cooldown : 0,
                        ability ? ability->BattlePetVisualID : 0,
                        ability ? ability->Flags : 0);

                    for (BattlePetAbilityTurnEntry const* turn :
                        sBattlePetAbilityTurnStore)
                    {
                        if (!turn ||
                            turn->BattlePetAbilityID != abilityID)
                            continue;

                        TC_LOG_INFO("server.loading",
                            "PB-EXP-003 turn: ability={}, turnId={}, order={}, turnType={}, eventType={}, visual={}",
                            abilityID,
                            turn->ID,
                            turn->OrderIndex,
                            turn->TurnTypeEnum,
                            turn->EventTypeEnum,
                            turn->BattlePetVisualID);

                        for (BattlePetAbilityEffectEntry const* effect :
                            sBattlePetAbilityEffectStore)
                        {
                            if (!effect ||
                                effect->BattlePetAbilityTurnID != turn->ID)
                                continue;

                            TC_LOG_INFO("server.loading",
                                "PB-EXP-003 effect: ability={}, turnId={}, effectId={}, order={}, property={}, auraAbility={}, visual={}, params=[{},{},{},{},{},{}]",
                                abilityID,
                                turn->ID,
                                effect->ID,
                                effect->OrderIndex,
                                effect->BattlePetEffectPropertiesID,
                                effect->AuraBattlePetAbilityID,
                                effect->BattlePetVisualID,
                                effect->Param[0],
                                effect->Param[1],
                                effect->Param[2],
                                effect->Param[3],
                                effect->Param[4],
                                effect->Param[5]);
                        }
                    }
                }

                LocaleConstant const locale =
                    GetSessionDbLocaleIndex();

                for (uint32 focusedAbilityID :
                    std::array<uint32, 2>{ 152, 379 })
                {
                    BattlePetAbilityEntry const* focusedAbility =
                        sBattlePetAbilityStore.LookupEntry(
                            focusedAbilityID);

                    if (!focusedAbility)
                    {
                        TC_LOG_ERROR("server.loading",
                            "PB-EXP-003 focused ability missing: ability={}",
                            focusedAbilityID);
                        continue;
                    }

                    std::string const& focusedName =
                        focusedAbility->Name[locale];
                    std::string const& focusedDescription =
                        focusedAbility->Description[locale];

                    TC_LOG_INFO("server.loading",
                        "PB-EXP-003 focused ability metadata: ability={}, name={}, description={}, petType={}, cooldown={}, visual={}, flags={}",
                        focusedAbilityID,
                        focusedName,
                        focusedDescription,
                        focusedAbility->PetTypeEnum,
                        focusedAbility->Cooldown,
                        focusedAbility->BattlePetVisualID,
                        focusedAbility->Flags);

                    uint32 focusedTurnCount = 0;
                    uint32 focusedEffectCount = 0;

                    for (BattlePetAbilityTurnEntry const* focusedTurn :
                        sBattlePetAbilityTurnStore)
                    {
                        if (!focusedTurn ||
                            focusedTurn->BattlePetAbilityID !=
                                focusedAbilityID)
                            continue;

                        ++focusedTurnCount;

                        TC_LOG_INFO("server.loading",
                            "PB-EXP-003 focused turn: ability={}, turnId={}, order={}, turnType={}, eventType={}, visual={}",
                            focusedAbilityID,
                            focusedTurn->ID,
                            focusedTurn->OrderIndex,
                            focusedTurn->TurnTypeEnum,
                            focusedTurn->EventTypeEnum,
                            focusedTurn->BattlePetVisualID);

                        for (BattlePetAbilityEffectEntry const* focusedEffect :
                            sBattlePetAbilityEffectStore)
                        {
                            if (!focusedEffect ||
                                focusedEffect->BattlePetAbilityTurnID !=
                                    focusedTurn->ID)
                                continue;

                            ++focusedEffectCount;

                            TC_LOG_INFO("server.loading",
                                "PB-EXP-003 focused effect: ability={}, turnId={}, effectId={}, order={}, property={}, auraAbility={}, visual={}, params=[{},{},{},{},{},{}]",
                                focusedAbilityID,
                                focusedTurn->ID,
                                focusedEffect->ID,
                                focusedEffect->OrderIndex,
                                focusedEffect->BattlePetEffectPropertiesID,
                                focusedEffect->AuraBattlePetAbilityID,
                                focusedEffect->BattlePetVisualID,
                                focusedEffect->Param[0],
                                focusedEffect->Param[1],
                                focusedEffect->Param[2],
                                focusedEffect->Param[3],
                                focusedEffect->Param[4],
                                focusedEffect->Param[5]);
                        }
                    }

                    TC_LOG_INFO("server.loading",
                        "PB-EXP-003 focused execution summary: ability={}, turns={}, effects={}",
                        focusedAbilityID,
                        focusedTurnCount,
                        focusedEffectCount);

                    uint32 stateCount = 0;

                    for (BattlePetAbilityStateEntry const* abilityState :
                        sBattlePetAbilityStateStore)
                    {
                        if (!abilityState ||
                            uint32(abilityState->BattlePetAbilityID) !=
                                focusedAbilityID)
                            continue;

                        ++stateCount;

                        BattlePetStateEntry const* stateDefinition =
                            sBattlePetStateStore.LookupEntry(
                                abilityState->BattlePetStateID);

                        TC_LOG_INFO("server.loading",
                            "PB-EXP-003 focused ability state: ability={}, rowId={}, stateId={}, stateLuaName={}, stateFlags={}, stateVisual={}, value={}",
                            focusedAbilityID,
                            abilityState->ID,
                            abilityState->BattlePetStateID,
                            stateDefinition ?
                                stateDefinition->LuaName :
                                "<missing>",
                            stateDefinition ?
                                stateDefinition->Flags :
                                0,
                            stateDefinition ?
                                stateDefinition->BattlePetVisualID :
                                0,
                            abilityState->Value);
                    }

                    TC_LOG_INFO("server.loading",
                        "PB-EXP-003 focused ability state summary: ability={}, stateRows={}",
                        focusedAbilityID,
                        stateCount);
                }

                TC_LOG_INFO("server.loading",
                    "PB-EXP-003 runtime DB2 inventory complete: species=75, uniqueAbilities={}",
                    speciesAbilities.size());

                _player->PlayerTalkClass->SendCloseGossip();
                SendNotification(
                    "Runtime DB2 pet ability inventory written to the server log.");
                return;
            }
            default:
                break;
        }
    }
    if (unit && unit->GetEntry() == 63596 &&
        gossipMenuItem->Sender == GOSSIP_SENDER_MAIN &&
        (gossipMenuItem->Action == GOSSIP_ACTION_INFO_DEF + 104 ||
         gossipMenuItem->Action == GOSSIP_ACTION_INFO_DEF + 106 ||
         gossipMenuItem->Action == GOSSIP_ACTION_INFO_DEF + 107 ||
         gossipMenuItem->Action == GOSSIP_ACTION_INFO_DEF + 108 ||
         gossipMenuItem->Action == GOSSIP_ACTION_INFO_DEF + 109 ||
         gossipMenuItem->Action == GOSSIP_ACTION_INFO_DEF + 110))
    {
        bool const forcePlayerMiss =
            gossipMenuItem->Action ==
                GOSSIP_ACTION_INFO_DEF + 106;
        bool const forcePoisonTickMiss =
            gossipMenuItem->Action ==
                GOSSIP_ACTION_INFO_DEF + 107;
        bool const forcePlayerCritical =
            gossipMenuItem->Action ==
                GOSSIP_ACTION_INFO_DEF + 108;
        bool const forcePlayerMaxVariance =
            gossipMenuItem->Action ==
                GOSSIP_ACTION_INFO_DEF + 109;
        bool const forcePoisonMinVariance =
            gossipMenuItem->Action ==
                GOSSIP_ACTION_INFO_DEF + 110;

        PetBattleTestState const& existingState = GetPetBattleTestState();

        if (existingState.Active)
        {
            TC_LOG_ERROR("server.loading",
                "PB-EXP-002 direct start rejected while battle is active: player={}, round={}",
                _player->GetGUID().ToString(),
                existingState.Round);
            _player->PlayerTalkClass->SendCloseGossip();
            return;
        }

        ClearPetBattleTestState(
            forcePlayerMiss ?
                "audrey_forced_miss_start" :
                (forcePoisonTickMiss ?
                    "audrey_forced_poison_tick_miss_start" :
                    (forcePlayerCritical ?
                        "audrey_forced_critical_start" :
                        (forcePlayerMaxVariance ?
                            "audrey_maximum_variance_start" :
                            (forcePoisonMinVariance ?
                                "audrey_minimum_poison_variance_start" :
                                "audrey_direct_start")))));

        float const battleFacing = _player->GetOrientation();
        float const axisX = std::cos(battleFacing);
        float const axisY = std::sin(battleFacing);
        // PB-EXP-005 delayed scene opening relocates the direct arena without moving Audrey.
        float const centerDistance = 0.0f;
        float const lateralDistance = 10.0f;
        float const participantHalfSpacing = 2.5f;
        float const lateralX = -axisY;
        float const lateralY = axisX;

        Position battleOrigin(
            _player->GetPositionX() +
                axisX * centerDistance +
                lateralX * lateralDistance,
            _player->GetPositionY() +
                axisY * centerDistance +
                lateralY * lateralDistance,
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

        TC_LOG_INFO("server.loading",
            "PB-EXP-002 direct Audrey selected: player={}, playerGuid={}, AudreyGuid={}, origin=({},{},{},{}), playerPosition=({},{},{}), opponentPosition=({},{},{})",
            _player->GetName(),
            _player->GetGUID().ToString(),
            unit->GetGUID().ToString(),
            battleOrigin.GetPositionX(),
            battleOrigin.GetPositionY(),
            battleOrigin.GetPositionZ(),
            battleOrigin.GetOrientation(),
            playerBattlePosition.GetPositionX(),
            playerBattlePosition.GetPositionY(),
            playerBattlePosition.GetPositionZ(),
            opponentBattlePosition.GetPositionX(),
            opponentBattlePosition.GetPositionY(),
            opponentBattlePosition.GetPositionZ());
        _player->PlayerTalkClass->SendCloseGossip();

        TC_LOG_INFO("server.loading",
            "PB-EXP-002 delayed direct scene selected without temporary anchor: player={}, AudreyGuid={}, origin=({},{},{}), playerPosition=({},{},{}), opponentPosition=({},{},{})",
            _player->GetGUID().ToString(),
            unit->GetGUID().ToString(),
            battleOrigin.GetPositionX(),
            battleOrigin.GetPositionY(),
            battleOrigin.GetPositionZ(),
            playerBattlePosition.GetPositionX(),
            playerBattlePosition.GetPositionY(),
            playerBattlePosition.GetPositionZ(),
            opponentBattlePosition.GetPositionX(),
            opponentBattlePosition.GetPositionY(),
            opponentBattlePosition.GetPositionZ());

        StartPetBattleTest(
            unit,
            battleOrigin,
            playerBattlePosition,
            opponentBattlePosition,
            0,
            false,
            ObjectGuid::Empty,
            forcePlayerMiss ?
                "PB-EXP-009" :
                (forcePoisonTickMiss ?
                    "PB-EXP-011" :
                    (forcePlayerCritical ?
                        "PB-EXP-012" :
                        (forcePlayerMaxVariance ?
                            "PB-EXP-014" :
                            (forcePoisonMinVariance ? "PB-EXP-015" : "PB-EXP-002")))));

        if (forcePlayerMiss)
        {
            GetPetBattleTestState().ForceNextPlayerMiss = true;
            TC_LOG_ERROR("network.opcode",
                "PB-EXP-009 forced miss armed: player={}, flag=0x0002",
                _player->GetGUID().ToString());
        }

        if (forcePoisonTickMiss)
        {
            GetPetBattleTestState().ForceNextPoisonTickMiss = true;
            TC_LOG_ERROR("network.opcode",
                "PB-EXP-011 forced poison tick miss armed: player={}, flag=0x0002",
                _player->GetGUID().ToString());
        }

        if (forcePlayerCritical)
        {
            GetPetBattleTestState().ForceNextPlayerCritical = true;
            TC_LOG_ERROR("network.opcode",
                "PB-EXP-012 forced critical armed: player={}, flag=0x0004, multiplier=1.5",
                _player->GetGUID().ToString());
        }

        if (forcePlayerMaxVariance)
        {
            GetPetBattleTestState().ForceNextPlayerMaxVariance = true;
            TC_LOG_ERROR("network.opcode",
                "PB-EXP-014 maximum variance armed: player={}, variancePct=110, suppressNaturalCrit=true",
                _player->GetGUID().ToString());
        }

        if (forcePoisonMinVariance)
        {
            GetPetBattleTestState().ForceNextPoisonTickMinVariance = true;
            TC_LOG_ERROR("network.opcode",
                "PB-EXP-015 minimum poison variance armed: player={}, variancePct=90, expectedTick=6",
                _player->GetGUID().ToString());
        }

        return;
    }
    if (unit && unit->GetEntry() == 63596 &&
        gossipMenuItem->Sender == GOSSIP_SENDER_MAIN &&
        gossipMenuItem->Action == GOSSIP_ACTION_INFO_DEF + 100)
    {
        TC_LOG_INFO("server.loading",
            "PB-EXP-001 native snake selected: player={}, playerGuid={}, AudreyGuid={}, spawnId={}",
            _player->GetName(),
            _player->GetGUID().ToString(),
            unit->GetGUID().ToString(),
            unit->GetSpawnId());

        constexpr uint32 TestOpponentCreatureId = 7565;

        WorldSession::PetBattleTestState& battleState =
            GetPetBattleTestState();

        if (battleState.Active)
        {
            TC_LOG_ERROR("server.loading",
                "Pet battle proxy spawn rejected while battle is active: player={}, round={}.",
                _player->GetGUID().ToString(),
                battleState.Round);
            _player->PlayerTalkClass->SendCloseGossip();
            return;
        }

        ClearPetBattleTestState("audrey_replace_stale_proxy");

        Position proxyPosition = _player->GetNearPosition(3.0f, 0.0f);

        TempSummon* proxy = _player->SummonCreature(
            TestOpponentCreatureId,
            proxyPosition,
            TEMPSUMMON_TIMED_DESPAWN,
            2min,
            0,
            0,
            _player->GetGUID());

        _player->PlayerTalkClass->SendCloseGossip();

        if (!proxy)
        {
            TC_LOG_ERROR("server.loading",
                "Pet battle native request proxy summon failed: player={}, creature={}.",
                _player->GetGUID().ToString(),
                TestOpponentCreatureId);
            return;
        }

        GetPetBattleTestState().ProxyGuid = proxy->GetGUID();

        proxy->SetNpcFlag(UNIT_NPC_FLAG_WILD_BATTLE_PET);
        proxy->SetWildBattlePetLevel(1);
        proxy->SetReactState(REACT_PASSIVE);
        proxy->SetImmuneToAll(true);

        TC_LOG_INFO("server.loading",
            "Pet battle native request proxy spawned: player={}, proxyGuid={}, creature={}, wildLevel={}, npcFlags={}, position=({},{},{}). Right-click the spawned pet.",
            _player->GetGUID().ToString(),
            proxy->GetGUID().ToString(),
            proxy->GetEntry(),
            proxy->GetWildBattlePetLevel(),
            AsUnderlyingType(proxy->GetNpcFlags()),
            proxy->GetPositionX(),
            proxy->GetPositionY(),
            proxy->GetPositionZ());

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
