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
        packet.AbilityID != 110 ||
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

    int32 const playerHealthBefore = state.PlayerHealth;
    int32 const opponentHealthBefore = state.OpponentHealth;

    int32 const baseDamage = 20;
    int32 const playerPowerPercent = state.PlayerRawPower * 5 / 100;
    int32 const opponentPowerPercent = state.OpponentRawPower * 5 / 100;

    int32 const playerDamage =
        baseDamage + (baseDamage * playerPowerPercent / 100);
    int32 const opponentDamage =
        baseDamage + (baseDamage * opponentPowerPercent / 100);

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
    playerAttack.AbilityEffectID = 277;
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
        opponentAttack.AbilityEffectID = 277;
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
        "Pet battle stateful round sent: player={}, clientRound={}, serverRound={}, playerDamage={}, opponentDamage={}, playerHealthBefore={}, playerHealthAfter={}, opponentHealthBefore={}, opponentHealthAfter={}, lethal={}, finalizing={}",
        _player->GetGUID().ToString(),
        packet.Round,
        state.Round,
        playerDamage,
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
    ClearPetBattleTestState();
}

void WorldSession::HandlePetBattleQuitNotify(WorldPackets::BattlePet::PetBattleQuitNotify& /*packet*/)
{
    TC_LOG_INFO("network",
        "Pet battle quit notify: player={}, guid={}",
        _player->GetName(),
        _player->GetGUID().ToString());

    WorldPackets::BattlePet::PetBattleFinished finished;
    SendPacket(finished.Write());
    ClearPetBattleTestState();
}
