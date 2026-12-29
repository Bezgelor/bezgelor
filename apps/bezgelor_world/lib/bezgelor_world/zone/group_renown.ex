defmodule BezgelorWorld.Zone.GroupRenown do
  @moduledoc """
  Renown paid to a group for a kill (docs/design/designed-values.md, Groups).

  Runs in the zone process and reads ETS only: no Repo, no GenServer.call. A member took part in
  the kill when they struck the killing blow, hit the creature (`CreatureCombat.took_part?/2`),
  or healed or shielded somebody the creature fought; drawing its attention is not enough. A
  member is judged by their own level, a mentor by the level they mentor at. It
  counts the eligible players of each group and queues a write on each character's background
  writer (`BezgelorDb.WriteBehind`), which works out the payment, writes it and tells the client
  after the commit.
  """

  alias BezgelorCore.Entity
  alias BezgelorCore.GroupRenown, as: CoreRenown
  alias BezgelorData.Store
  alias BezgelorDb.{BotNames, WriteBehind}
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerChannelUpdateLoot, ServerCombatReward}
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.KillExperience
  alias BezgelorWorld.Rewards.RotationEssence
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @currency_renown 2

  # Enemies that others call during a fight: they pay no renown, their experience is as before.
  @called_in_fights [
    # Ruins of Kel Voreth: Blood Pit Skeleton, Kel Voreth Skeleton, Enslaved Probe (two rows)
    50_998,
    51_478,
    37_791,
    37_792,
    # Sanctuary of the Swordmaiden: Corrupted Spiderling
    43_946,
    # The Siege of Tempest Refuge: Exile and Dominion Hellfire Probe
    47_163,
    47_164,
    # Skullcano: Grim-Grim Spirit
    39_833,
    # War of the Wilds: Phantasmal Clone (two rows), Maimbot R4 (two rows), Umbra's and Shadovin's Decoy
    44_269,
    44_280,
    25_887,
    25_890,
    52_607,
    52_608
  ]

  @doc """
  Pay group renown for a kill. `killer` is the player who struck the killing blow, `credited` the
  players `GroupHooks.credited/3` gave the kill to (cut to `state.player_info`) and `creature` the
  creature that died. A credited member took part when they are `killer`, hit the creature or
  healed or shielded somebody it fought; the others in the group count toward its size but not
  toward the two who must have taken part. An enemy that others call during a fight
  (`@called_in_fights`) pays nobody. `state` is the zone as it stood before the kill gave
  anybody experience: a level gained by the kill does not count for it.
  """
  @spec killed(map(), non_neg_integer(), [non_neg_integer()], Entity.t()) :: :ok
  def killed(_state, _killer, _credited, %Entity{creature_id: id}) when id in @called_in_fights,
    do: :ok

  def killed(state, killer, credited, %Entity{creature_id: creature_id, guid: creature_guid} = creature) do
    creature_level = creature.level || 1
    dead = state.zone_creatures.creatures[creature_guid]

    eligible =
      Enum.filter(credited, fn guid ->
        info = state.player_info[guid]
        level = level(state.entities[guid], info)

        info != nil and info[:boost] != true and not bot?(info) and
          KillExperience.gives?(creature_id, creature_level, level, state.zone_id)
      end)

    for {group_id, players} <- group_players(state, eligible) do
      took_part =
        Enum.count(players, fn player ->
          player.guid == killer or CreatureCombat.took_part?(dead, player.guid)
        end)

      size = length(players)

      if took_part >= 2 and not (Manager.raid?(group_id) and Rules.kind(state.zone_id) != :raid) do
        pay_group(state, creature_id, creature_level, players, size, took_part)
      end
    end

    :ok
  end

  # A mentor (`Instance.set_mentor_level/3`) plays at the level they mentor at, and the kill is judged
  # by it. A run that scales its players (`LevelScaling.rally_level/2`) changes nothing: only
  # `:effective_level` holds that, and it is not asked.
  defp level(entity, info) do
    real = if entity, do: entity.level || 1, else: 1
    mentored = info && info[:mentor_level]
    if is_integer(mentored) and mentored > 0, do: min(real, mentored), else: real
  end

  # A bot neither counts toward a group nor is paid; a missing or non-binary name is a person's.
  defp bot?(info) do
    case info[:character] do
      %{name: name} when is_binary(name) -> BotNames.bot?(name)
      _ -> false
    end
  end

  defp group_players(state, guids) do
    Enum.reduce(guids, %{}, fn guid, acc ->
      info = state.player_info[guid]

      with %{character: %{id: cid}} <- info,
           group_id when group_id != nil <- Manager.group_id(cid) do
        entry = %{guid: guid, cid: cid, info: info}
        Map.update(acc, group_id, [entry], &[entry | &1])
      else
        _ -> acc
      end
    end)
  end

  defp pay_group(state, creature_id, creature_level, players, size, took_part) do
    difficulty_id = difficulty_id(creature_id)
    base = CoreRenown.amount(difficulty_id, creature_level, size, false)

    if base > 0 do
      limited? = Rules.kind(state.zone_id) not in [:dungeon, :adventure, :expedition, :raid]

      for %{cid: cid, guid: guid, info: info} <- players do
        pay(%{
          cid: cid,
          guid: guid,
          connection: info[:connection],
          account_id: account_id(info),
          difficulty_id: difficulty_id,
          creature_level: creature_level,
          creature_id: creature_id,
          size: size,
          took_part: took_part,
          limited?: limited?,
          zone_id: state.zone_id,
          instance_id: state.instance_id
        })
      end
    end
  end

  defp pay(p) do
    ref = make_ref()
    key = {__MODULE__, ref}
    limited? = p.limited?

    # The day of the kill, not of the write: a write that lands after 10:00 UTC counts for the kill's day.
    day = if limited?, do: quest_day(), else: nil

    fun = fn ->
      tier = BezgelorWorld.Account.Tier.of(p.account_id)
      amount = CoreRenown.amount(p.difficulty_id, p.creature_level, p.size, tier == 1)

      case BezgelorDb.Inventory.add_renown(p.cid, amount, day) do
        {:ok, paid, total} ->
          Process.put(key, {paid, total})
          :ok

        {:error, reason} ->
          {:error, reason}
      end
    end

    told = fn
      :ok ->
        case Process.delete(key) do
          {paid, total} when paid > 0 -> told(p, paid, total)
          _ -> :ok
        end

      _ ->
        Process.delete(key)
    end

    WriteBehind.enqueue(p.cid, :currency, fun, what: "group renown", after: told)
  end

  defp quest_day, do: RotationEssence.quest_day(DateTime.utc_now())

  defp told(p, paid, total) do
    if p.connection do
      send_packet(p.connection, %ServerChannelUpdateLoot{currency_id: @currency_renown, amount: paid})
      send_packet(p.connection, ServerCombatReward.currency(@currency_renown, total))
    end

    BezgelorWorld.EconomyEvents.currency(p.cid, @currency_renown, paid, total, :group_kill, %{
      creature_id: p.creature_id,
      world_id: p.zone_id,
      group_size: p.size,
      took_part: p.took_part
    })

    # A contract that counts earned Renown. A player who left the zone before the write was done has
    # the Renown, but the step does not move.
    Instance.quest_objective({p.zone_id, p.instance_id}, p.guid, 42, @currency_renown, paid)
    :ok
  end

  defp send_packet(connection, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
  end

  defp difficulty_id(creature_id) do
    case Store.get(:creatures, creature_id) do
      {:ok, creature} -> Map.get(creature, :difficulty_id)
      _ -> nil
    end
  end

  defp account_id(info) do
    case info[:character] do
      %{account_id: id} -> id
      _ -> nil
    end
  end
end
