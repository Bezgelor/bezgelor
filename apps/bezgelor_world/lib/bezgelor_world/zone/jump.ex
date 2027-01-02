defmodule BezgelorWorld.Zone.Jump do
  @moduledoc """
  Whether a player is in a jump: what Prerequisite type 86 asks (`Spell.Prerequisite`), and with it the attacks a jump
  avoids (Thunderfoot's Seismic Tremor, King Plush's King Crusher, ...).

  **The source is the client's own state**, not heights. The client keeps the movement state flags its condition reads
  (bit 0x40 of the dword at +0x1070, case 0x56 of 0x1404a2100) and sends them as SetState in its movement packets
  when they change, every 125 ms at most (reference). Its take-off sets the bit; a fall has other bits (0x4, 0x8), so
  who walks off a ledge, is thrown up or rides a lift is not jumping, and who stands on a crate or a bridge the
  server knows nothing of is on the ground, because the client's own collision says so.

  A launch (a jump pad, a trampoline, a hoverboard ramp: ForcedMove kind 11 and up) is no jump either: the client's
  function for it (0x1403a0670) clears the field behind the bit (reference). A longer jump by a device or a zone (jump
  height, low gravity) is one, for as long as any other.

  The rest is ours (docs/design/designed-values.md, "A jump avoids the attacks that ask for it"):

    * a jump counts for at most `@longest_ms`, so gliding, low gravity or a jump off a cliff do not
      protect until the landing. A new jump starts a new count, also when the client reports no landing between the two:
      a rise after a descent within those 2 s, with the bit still set, is one. Later than that only a reported landing
      or launch ends the old jump: its report may have been lost, and the ground goes up and down too.
    * it still counts `@landing_ms` after the client reported the landing: a hit that is dealt just after that packet
      was on its way while the player was in the air.
    * the bit together with "on the ground" (0x100) or "swimming or free" (0x80) is no jump.

  `player_info` holds it under `:jump`: `%{since: ms, landed_at: ms | nil, y: height | nil, falling?: boolean}`, absent
  until the first jump. Nothing runs on a tick: a report and a step write it, `jumping?/2` answers when a row asks.
  """

  import Bitwise

  # NexusForever `StateFlags`.
  @jump 0x40
  @free 0x80
  @ground 0x100

  # One send interval of the client (125 ms, 0x140c3a004).
  @landing_ms 125
  # About two and a half normal jumps (0.8 s from the client's gravity 32 and jump height 2.5 m).
  @longest_ms 2_000
  # A rise of more than this after a descent is another jump, not a slope under the feet of a slow fall.
  @rise_m 0.1

  @doc "How long a jump counts after its landing was reported, in ms."
  @spec landing_ms() :: pos_integer()
  def landing_ms, do: @landing_ms

  @doc "The longest a single jump counts, in ms."
  @spec longest_ms() :: pos_integer()
  def longest_ms, do: @longest_ms

  @doc "The client reported movement state `flags` for player `guid`."
  @spec reported(map(), non_neg_integer(), non_neg_integer(), integer()) :: map()
  def reported(state, guid, flags, now \\ now()) do
    case state.player_info do
      %{^guid => info} -> put(state, guid, info, report(info[:jump], flags, now))
      _ -> state
    end
  end

  @doc "Player `guid` moved to `position`. Only a jump under way reads it."
  @spec moved(map(), non_neg_integer(), tuple(), integer()) :: map()
  def moved(state, guid, {_x, y, _z}, now \\ now()) do
    case state.player_info do
      %{^guid => %{jump: %{landed_at: nil} = jump} = info} ->
        put(state, guid, info, step(jump, y, now))

      _ ->
        state
    end
  end

  @doc "Is a player whose `:jump` is `jump` in a jump at `now`? Without one, no."
  @spec jumping?(map() | nil, integer()) :: boolean()
  def jumping?(jump, now \\ now())
  def jumping?(%{since: since, landed_at: nil}, now), do: now - since <= @longest_ms

  def jumping?(%{since: since, landed_at: at}, now),
    do: at - since <= @longest_ms and now - at <= @landing_ms

  def jumping?(_jump, _now), do: false

  @doc "A jump that began at `now`: for a caller that asks what a row would do to a unit in one."
  @spec started(integer()) :: map()
  def started(now \\ now()), do: take_off(nil, now)

  defp report(jump, flags, now) do
    case {up?(flags), jump} do
      # The client repeats its state (after a teleport), or another flag changed.
      {true, %{landed_at: nil}} -> jump
      {true, _} -> take_off(nil, now)
      {false, %{landed_at: nil}} -> %{jump | landed_at: now}
      {false, _} -> jump
    end
  end

  defp up?(flags), do: (flags &&& @jump) != 0 and (flags &&& (@free ||| @ground)) == 0

  defp take_off(y, now), do: %{since: now, landed_at: nil, y: y, falling?: false}

  # The height is kept only to see a rise after a descent, while the jump counts.
  defp step(%{since: since} = jump, _y, now) when now - since > @longest_ms, do: jump
  defp step(%{y: nil} = jump, y, _now), do: %{jump | y: y}
  defp step(%{y: last} = jump, y, _now) when y < last, do: %{jump | y: y, falling?: true}
  defp step(%{falling?: true, y: last}, y, now) when y > last + @rise_m, do: take_off(y, now)
  defp step(%{falling?: true} = jump, _y, _now), do: jump
  defp step(jump, y, _now), do: %{jump | y: y}

  defp put(state, _guid, %{jump: jump}, jump), do: state
  defp put(state, _guid, _info, nil), do: state

  defp put(state, guid, info, jump),
    do: put_in(state.player_info[guid], Map.put(info, :jump, jump))

  defp now, do: System.monotonic_time(:millisecond)
end
