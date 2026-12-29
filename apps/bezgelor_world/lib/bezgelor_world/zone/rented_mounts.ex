defmodule BezgelorWorld.Zone.RentedMounts do
  @moduledoc """
  The mount of a Provisionary licence is in the client's spell book only while the licence lasts.

  The licence's spell unlocks its mount (UnlockMount) and puts on the buff that summoning asks for. Of the client's 221
  UnlockMount rows three have a duration: the Velocirex and the Equivar licence's (77357, 77503: two hours) and the
  Cold-Weather one's (80223: one hour), each as long as the buff. So the unlock ends with the licence. While the mount is
  in the book, the client refuses the licence itself (cast check 0x1403b1780, case UnlockMount: ItemAlreadyUnlocked,
  "You've already unlocked this item") and sends nothing: with the mount left in the book, a second licence could never
  be used (GitHub #2921, #1484).

  Only the book entry changes (`AbilityPackets.rented_mount_packet/2`): when the buff comes on or goes, and at an entry
  without one. The mount stays in the character's collection, and its ability item in its slot. No other spell unlocks
  these three mounts, so nobody can own one for good. A licence that runs out during a ride does not end the ride: the
  mount key casts the mount's spell, so the client keeps it until the player is on foot.
  """

  alias BezgelorProtocol.{AbilityPackets, Connection}

  @doc """
  The player (`info`) came in and the buffs that came along are on: of `mounts` (Spell4Base ids) those go out of the
  book that have no licence now. One that ran out while the client loaded counts for nothing.
  """
  @spec entered(map(), [non_neg_integer()]) :: :ok
  def entered(info, mounts) do
    paid = licences(info)
    for base <- mounts, base not in paid, do: send_known(Map.get(info, :connection), base, false)
    :ok
  end

  @doc "Buffs came on or went (`info` is the player after it): a rented mount is known as long as one of its licences is on."
  @spec aura_events(map() | nil, [tuple()]) :: :ok
  def aura_events(nil, _events), do: :ok

  def aura_events(info, events) do
    changed =
      for event <- events,
          elem(event, 0) in [:added, :removed],
          base = rented(elem(event, 1)),
          uniq: true,
          do: base

    if changed != [] do
      for base <- changed,
          base in licences(info) or not rides?(info, base),
          do: send_known(Map.get(info, :connection), base, base in licences(info))
    end

    :ok
  end

  @doc "The player (`info`, on foot again) left `mount`: a rented one whose licence ran out during the ride goes now."
  @spec dismounted(map(), map()) :: :ok
  def dismounted(info, mount) do
    base = AbilityPackets.rented_mount_base(Map.get(mount, :spell4_id))
    if base && base not in licences(info), do: send_known(Map.get(info, :connection), base, false)
    :ok
  end

  defp licences(info),
    do: for({_key, aura} <- Map.get(info, :auras) || %{}, base = rented(aura), do: base)

  defp rides?(info, base) do
    case Map.get(info, :mount) do
      %{spell4_id: spell4_id} -> AbilityPackets.rented_mount_base(spell4_id) == base
      _ -> false
    end
  end

  defp rented(aura), do: AbilityPackets.rented_mount(Map.get(aura, :spell4_id))

  defp send_known(connection, base, known?) when is_pid(connection) do
    {opcode, data} = AbilityPackets.rented_mount_packet(base, known?)
    Connection.send_packet(connection, opcode, data)
  end

  defp send_known(_connection, _base, _known?), do: :ok
end
