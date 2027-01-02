defmodule BezgelorWorld.Zone.KillChains do
  @moduledoc """
  A player's multi-kills in a zone (`BezgelorCore.KillChain`): Double Kill, Triple Kill and so on.

  What counts is a creature that gives the player experience (the objective of contract 9937 says
  "on creatures that grant experience"), at the level cap too, killed by the player's own blow or a
  pet's: the client's CombatLogKillStreak event names "the unit that got the kill streak ... the
  current player or one of their pets". Group members' kills do not count for each other.

  At each step of the chain the player, and nobody else, gets ServerCombatReward (0x0919) with stat 25
  (KillChain), the length of the chain and its CombatReward row. The client (0x3c7ac0) raises the
  floating text, plays the row's voice and builds the combat log's CombatLogKillStreak line itself
  (0x3c8493), so ServerCombatLog type 20, which raises the same event, is not sent as well.

  A step is sent at once, with no queue or delay here, also when one blow reaches several: the client
  spaces them. It puts them in a queue of its own (0x4cfa80), shows one, waits until that one is over
  and half a second more (GameFormula 1169), and drops what has waited longer than five seconds
  (0x4cf990; PlayerNotificationType 3). A player sees a call every 2.2 s, and misses some of the steps
  when many creatures die in a few seconds; they count all the same. Of calls that reach the queue in
  one frame the last can overtake the others (they are ordered by priority and time alone, 0x4cf730):
  eight creatures killed at once are shown as Double Kill, Triple Kill and Kill Chain x8.

  Each step counts for the objectives of type 44 (CombatMomentum, by CombatReward row) and the
  achievements of type 61, the guild's as well. A Godly Kill told again counts for neither. Nothing is
  kept: a chain ends with its window, or when the player leaves the zone.
  """

  alias BezgelorCore.{Entity, KillChain}
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorWorld.{KillExperience, Progress}
  alias BezgelorWorld.Zone.PlayerQuests

  # CodeEnumCombatMomentum KillChain
  @stat_kill_chain 25
  # QuestObjectiveType CombatMomentum
  @objective_combat_momentum 44

  @doc """
  Player `killer` killed `creature`, whose kill pays experience, at `now` (nil or another unit: nobody's
  multi-kill). `effect` as in `ActivityHooks`.
  """
  @spec killed(map(), non_neg_integer() | nil, Entity.t(), integer(), (map(), tuple() -> map())) ::
          map()
  def killed(state, killer, creature, now, effect) do
    with %{^killer => info} <- state.player_info,
         %Entity{} = player <- Map.get(state.entities, killer),
         false <- info[:boost] == true,
         true <-
           KillExperience.gives?(
             creature.creature_id,
             creature.level || 1,
             player.level || 1,
             state.zone_id
           ) do
      {chain, call} = KillChain.kill(info[:kill_chain], now)
      state = put_in(state.player_info[killer], Map.put(info, :kill_chain, chain))

      case call do
        nil ->
          state

        {:step, reward} ->
          send_step(info.connection, elem(chain, 0), reward)
          credit(state, killer, info, reward, effect)

        {:again, reward} ->
          send_step(info.connection, elem(chain, 0), reward)
          state
      end
    else
      _ -> state
    end
  end

  defp credit(state, killer, info, reward, effect) do
    with %{character: %{id: id}} <- info, do: Progress.publish(id, {:combat_reward, reward})

    effect.(
      state,
      {:player_quests, killer, &PlayerQuests.objective(&1, @objective_combat_momentum, reward, 1)}
    )
  end

  defp send_step(connection, kills, reward) do
    packet = %ServerCombatReward{
      stat: @stat_kill_chain,
      new_value: kills,
      combat_reward_id: reward
    }

    {:ok, writer} = ServerCombatReward.write(packet, PacketWriter.new())

    Connection.send_packet(
      connection,
      ServerCombatReward.opcode(),
      PacketWriter.to_binary(writer)
    )
  end
end
