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

#include "BattlePetPackets.h"

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::BattlePetSlot const& slot)
{
    data << (slot.Pet.Guid.IsEmpty() ? ObjectGuid::Create<HighGuid::BattlePet>(0) : slot.Pet.Guid);
    data << uint32(slot.CollarID);
    data << uint8(slot.Index);
    data.WriteBit(slot.Locked);
    data.FlushBits();

    return data;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::BattlePet const& pet)
{
    data << pet.Guid;
    data << uint32(pet.Species);
    data << uint32(pet.CreatureID);
    data << uint32(pet.DisplayID);
    data << uint16(pet.Breed);
    data << uint16(pet.Level);
    data << uint16(pet.Exp);
    data << uint16(pet.Flags);
    data << uint32(pet.Power);
    data << uint32(pet.Health);
    data << uint32(pet.MaxHealth);
    data << uint32(pet.Speed);
    data << uint8(pet.Quality);
    data.WriteBits(pet.Name.size(), 7);
    data.WriteBit(pet.OwnerInfo.has_value());
    data.WriteBit(false); // NoRename
    data.FlushBits();

    data.WriteString(pet.Name);

    if (pet.OwnerInfo)
    {
        data << pet.OwnerInfo->Guid;
        data << uint32(pet.OwnerInfo->PlayerVirtualRealm);
        data << uint32(pet.OwnerInfo->PlayerNativeRealm);
    }

    return data;
}

WorldPacket const* WorldPackets::BattlePet::BattlePetJournal::Write()
{
    _worldPacket << uint16(Trap);
    _worldPacket << uint32(Slots.size());
    _worldPacket << uint32(Pets.size());
    _worldPacket.WriteBit(HasJournalLock);
    _worldPacket.FlushBits();

    for (BattlePetSlot const& slot : Slots)
        _worldPacket << slot;

    for (BattlePet const& pet : Pets)
        _worldPacket << pet;

    return &_worldPacket;
}

WorldPacket const* WorldPackets::BattlePet::BattlePetUpdates::Write()
{
    _worldPacket << uint32(Pets.size());
    _worldPacket.WriteBit(PetAdded);
    _worldPacket.FlushBits();

    for (BattlePet const& pet : Pets)
        _worldPacket << pet;

    return &_worldPacket;
}

WorldPacket const* WorldPackets::BattlePet::PetBattleSlotUpdates::Write()
{
    _worldPacket << uint32(Slots.size());
    _worldPacket.WriteBit(NewSlot);
    _worldPacket.WriteBit(AutoSlotted);
    _worldPacket.FlushBits();

    for (auto const& slot : Slots)
        _worldPacket << slot;

    return &_worldPacket;
}

void WorldPackets::BattlePet::BattlePetSetBattleSlot::Read()
{
    _worldPacket >> PetGuid;
    _worldPacket >> Slot;
}

void WorldPackets::BattlePet::BattlePetModifyName::Read()
{
    _worldPacket >> PetGuid;
    uint32 nameLength = _worldPacket.ReadBits(7);
    bool hasDeclinedNames = _worldPacket.ReadBit();

    if (hasDeclinedNames)
    {
        DeclinedNames = std::make_unique<DeclinedName>();
        uint8 declinedNameLengths[MAX_DECLINED_NAME_CASES];

        for (uint8 i = 0; i < MAX_DECLINED_NAME_CASES; ++i)
            declinedNameLengths[i] = _worldPacket.ReadBits(7);

        for (uint8 i = 0; i < MAX_DECLINED_NAME_CASES; ++i)
            DeclinedNames->name[i] = _worldPacket.ReadString(declinedNameLengths[i]);
    }

    Name = _worldPacket.ReadString(nameLength);
}

void WorldPackets::BattlePet::QueryBattlePetName::Read()
{
    _worldPacket >> BattlePetID;
    _worldPacket >> UnitGUID;
}

WorldPacket const* WorldPackets::BattlePet::QueryBattlePetNameResponse::Write()
{
    _worldPacket << BattlePetID;
    _worldPacket << int32(CreatureID);
    _worldPacket << Timestamp;

    _worldPacket.WriteBit(Allow);

    if (Allow)
    {
        _worldPacket.WriteBits(Name.length(), 8);
        _worldPacket.WriteBit(HasDeclined);

        for (uint8 i = 0; i < MAX_DECLINED_NAME_CASES; ++i)
            _worldPacket.WriteBits(DeclinedNames.name[i].length(), 7);

        for (uint8 i = 0; i < MAX_DECLINED_NAME_CASES; ++i)
            _worldPacket.WriteString(DeclinedNames.name[i]);

        _worldPacket.WriteString(Name);
    }

    _worldPacket.FlushBits();

    return &_worldPacket;
}

void WorldPackets::BattlePet::BattlePetDeletePet::Read()
{
    _worldPacket >> PetGuid;
}

void WorldPackets::BattlePet::BattlePetSetFlags::Read()
{
    _worldPacket >> PetGuid;
    _worldPacket >> Flags;
    ControlType = _worldPacket.ReadBits(2);
}

void WorldPackets::BattlePet::BattlePetClearFanfare::Read()
{
    _worldPacket >> PetGuid;
}

void WorldPackets::BattlePet::CageBattlePet::Read()
{
    _worldPacket >> PetGuid;
}

WorldPacket const* WorldPackets::BattlePet::BattlePetDeleted::Write()
{
    _worldPacket << PetGuid;

    return &_worldPacket;
}

WorldPacket const* WorldPackets::BattlePet::BattlePetError::Write()
{
    _worldPacket.WriteBits(Result, 4);
    _worldPacket << int32(CreatureID);

    return &_worldPacket;
}

void WorldPackets::BattlePet::BattlePetSummon::Read()
{
    _worldPacket >> PetGuid;
}

void WorldPackets::BattlePet::BattlePetUpdateNotify::Read()
{
    _worldPacket >> PetGuid;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleLocation const& location)
{
    data << int32(location.LocationResult);
    data << location.BattleOrigin;

    for (TaggedPosition<Position::XYZ> const& playerPosition :
        location.PlayerPositions)
    {
        data << playerPosition;
    }

    return data;
}

ByteBuffer& operator>>(ByteBuffer& data, WorldPackets::BattlePet::PetBattleLocation& location)
{
    data >> location.LocationResult;
    data >> location.BattleOrigin;

    for (TaggedPosition<Position::XYZ>& playerPosition :
        location.PlayerPositions)
    {
        data >> playerPosition;
    }

    return data;
}

WorldPacket const* WorldPackets::BattlePet::PetBattleFinalizeLocation::Write()
{
    _worldPacket << Location;
    return &_worldPacket;
}

void WorldPackets::BattlePet::PetBattleRequestWild::Read()
{
    _worldPacket >> Battle.TargetGUID;
    _worldPacket >> Battle.Location;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleAbility const& ability)
{
    data << int32(ability.AbilityID);
    data << int16(ability.CooldownRemaining);
    data << int16(ability.LockdownRemaining);
    data << uint8(ability.AbilityIndex);
    data << uint8(ability.Pboid);
    return data;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleAura const& aura)
{
    data << int32(aura.AbilityID);
    data << uint32(aura.InstanceID);
    data << int32(aura.RoundsRemaining);
    data << int32(aura.CurrentRound);
    data << uint8(aura.CasterPBOID);
    return data;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattlePetUpdate const& update)
{
    data << update.Pet.Guid;
    data << uint32(update.Pet.Species);
    data << uint32(update.Pet.DisplayID);
    data << uint32(update.Pet.CreatureID);
    data << uint16(update.Pet.Level);
    data << uint16(update.Pet.Exp);
    data << uint32(update.Pet.Health);
    data << uint32(update.Pet.MaxHealth);
    data << uint32(update.Pet.Power);
    data << uint32(update.Pet.Speed);
    data << uint32(update.NpcTeamMemberID);
    data << uint16(update.Pet.Quality);
    data << uint16(update.StatusFlags);
    data << uint8(update.Slot);

    data << uint32(update.Abilities.size());
    data << uint32(update.Auras.size());
    data << uint32(update.States.size());

    for (WorldPackets::BattlePet::PetBattleAbility const& ability : update.Abilities)
        data << ability;

    for (WorldPackets::BattlePet::PetBattleAura const& aura : update.Auras)
        data << aura;

    for (auto const& [stateId, stateValue] : update.States)
    {
        data << uint32(stateId);
        data << int32(stateValue);
    }

    data.WriteBits(update.Pet.Name.size(), 7);
    data.WriteString(update.Pet.Name);

    return data;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattlePlayerUpdate const& update)
{
    data << update.CharacterID;
    data << int32(update.TrapAbilityID);
    data << int32(update.TrapStatus);
    data << uint16(update.RoundTimeSecs);
    data << int8(update.FrontPet);
    data << uint8(update.InputFlags);

    data.WriteBits(update.Pets.size(), 2);
    data.FlushBits();

    for (WorldPackets::BattlePet::PetBattlePetUpdate const& pet : update.Pets)
        data << pet;

    return data;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleEnviroUpdate const& update)
{
    data << uint32(update.Auras.size());
    data << uint32(update.States.size());

    for (WorldPackets::BattlePet::PetBattleAura const& aura : update.Auras)
        data << aura;

    for (auto const& [stateId, stateValue] : update.States)
    {
        data << uint32(stateId);
        data << int32(stateValue);
    }

    return data;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleFullUpdate const& update)
{
    for (WorldPackets::BattlePet::PetBattlePlayerUpdate const& player : update.Players)
        data << player;

    for (WorldPackets::BattlePet::PetBattleEnviroUpdate const& enviro : update.Enviros)
        data << enviro;

    data << uint16(update.WaitingForFrontPetsMaxSecs);
    data << uint16(update.PvpMaxRoundTime);
    data << uint32(update.CurRound);
    data << uint32(update.NpcCreatureID);
    data << uint32(update.NpcDisplayID);
    data << int8(update.CurPetBattleState);
    data << uint8(update.ForfeitPenalty);
    data << update.InitialWildPetGUID;
    data.WriteBit(update.IsPVP);
    data.WriteBit(update.CanAwardXP);
    data.FlushBits();

    return data;
}

WorldPacket const* WorldPackets::BattlePet::PetBattleInitialUpdate::Write()
{
    _worldPacket << MsgData;
    return &_worldPacket;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleEffectTarget const& target)
{
    data.FlushBits();
    data.WriteBits(target.Type, 4);
    data << int8(target.Petx);

    switch (target.Type)
    {
        case WorldPackets::BattlePet::PET_BATTLE_EFFECT_TARGET_EX_STATE:
            data << uint32(target.StateID);
            data << int32(target.StateValue);
            break;
        case WorldPackets::BattlePet::PET_BATTLE_EFFECT_TARGET_EX_PET:
            data << int32(target.Health);
            break;
        default:
            break;
    }

    return data;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleEffect const& effect)
{
    data << uint32(effect.AbilityEffectID);
    data << uint16(effect.Flags);
    data << uint16(effect.SourceAuraInstanceID);
    data << uint16(effect.TurnInstanceID);
    data << uint8(effect.EffectType);
    data << int8(effect.CasterPBOID);
    data << uint8(effect.StackDepth);
    data << uint32(effect.Targets.size());

    for (WorldPackets::BattlePet::PetBattleEffectTarget const& target : effect.Targets)
        data << target;

    return data;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleRoundResult const& update)
{
    data << uint32(update.CurRound);
    data << uint8(update.NextPetBattleState);
    data << uint32(update.Effects.size());

    for (uint8 i = 0; i < WorldPackets::BattlePet::PetBattleParticipantCount; ++i)
    {
        data << uint8(update.NextInputFlags[i]);
        data << uint8(update.NextTrapStatus[i]);
        data << uint16(update.RoundTimeSecs[i]);
    }

    data << uint32(update.Abilities.size());

    for (WorldPackets::BattlePet::PetBattleAbility const& ability : update.Abilities)
        data << ability;

    data.FlushBits();
    data.WriteBits(update.PetXDied.size(), 3);

    for (WorldPackets::BattlePet::PetBattleEffect const& effect : update.Effects)
        data << effect;

    for (uint8 petId : update.PetXDied)
        data << uint8(petId);

    return data;
}

WorldPacket const* WorldPackets::BattlePet::PetBattleRound::Write()
{
    _worldPacket << MsgData;
    return &_worldPacket;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleFinalPet const& pet)
{
    data << pet.Guid;
    data << uint16(pet.Level);
    data << uint16(pet.Xp);
    data << uint32(pet.Health);
    data << uint32(pet.MaxHealth);
    data << uint16(pet.InitialLevel);
    data << uint8(pet.Pboid);

    data.WriteBit(pet.Captured);
    data.WriteBit(pet.SeenAction);
    data.WriteBit(pet.Caged);
    data.WriteBit(pet.AwardedXP);
    data.FlushBits();

    return data;
}

ByteBuffer& operator<<(ByteBuffer& data, WorldPackets::BattlePet::PetBattleFinalRoundResult const& update)
{
    data.FlushBits();
    data.WriteBit(update.Abandoned);
    data.WriteBit(update.PvpBattle);

    for (bool winner : update.Winner)
        data.WriteBit(winner);

    data.FlushBits();

    for (uint32 npcCreatureID : update.NpcCreatureID)
        data << uint32(npcCreatureID);

    data << uint32(update.Pets.size());

    for (WorldPackets::BattlePet::PetBattleFinalPet const& pet : update.Pets)
        data << pet;

    return data;
}

WorldPacket const* WorldPackets::BattlePet::PetBattleFinalRound::Write()
{
    _worldPacket << MsgData;
    return &_worldPacket;
}

void WorldPackets::BattlePet::PetBattleInput::Read()
{
    TC_LOG_ERROR("network.opcode",
        "Pet battle test input parser begin: bytes={}, rpos={}, wpos={}",
        _worldPacket.size(),
        _worldPacket.rpos(),
        _worldPacket.wpos());
    _worldPacket.hexlike();

    _worldPacket >> MoveType;
    TC_LOG_ERROR("network.opcode",
        "Pet battle test input parser after MoveType: value={}, rpos={}",
        MoveType,
        _worldPacket.rpos());

    _worldPacket >> NewFrontPet;
    TC_LOG_ERROR("network.opcode",
        "Pet battle test input parser after NewFrontPet: value={}, rpos={}",
        NewFrontPet,
        _worldPacket.rpos());

    _worldPacket >> DebugFlags;
    TC_LOG_ERROR("network.opcode",
        "Pet battle test input parser after DebugFlags: value={}, rpos={}",
        DebugFlags,
        _worldPacket.rpos());

    _worldPacket >> BattleInterrupted;
    TC_LOG_ERROR("network.opcode",
        "Pet battle test input parser after BattleInterrupted: value={}, rpos={}",
        BattleInterrupted,
        _worldPacket.rpos());

    _worldPacket >> AbilityID;
    TC_LOG_ERROR("network.opcode",
        "Pet battle test input parser after AbilityID: value={}, rpos={}",
        AbilityID,
        _worldPacket.rpos());

    _worldPacket >> Round;
    TC_LOG_ERROR("network.opcode",
        "Pet battle test input parser after Round: value={}, rpos={}",
        Round,
        _worldPacket.rpos());

    IgnoreAbandonPenalty = _worldPacket.ReadBit();
    TC_LOG_ERROR("network.opcode",
        "Pet battle test input parser complete: ignoreAbandonPenalty={}, rpos={}, wpos={}",
        IgnoreAbandonPenalty,
        _worldPacket.rpos(),
        _worldPacket.wpos());
}

void WorldPackets::BattlePet::PetBattleReplaceFrontPet::Read()
{
    _worldPacket >> FrontPet;
}
