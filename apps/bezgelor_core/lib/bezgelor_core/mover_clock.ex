defmodule BezgelorCore.MoverClock do
  @moduledoc """
  The difference between a player's own client clock and the entity clock (`BezgelorCore.EntityClock`).

  The times in a client's movement packets count from its own start. The clients that watch the player
  fit one clock per unit to every time they are sent for it, starting with the time in its
  ServerEntityCreate, and drop a time that is before the newest one (WildStar64.exe 0x14079ab90).
  So the times have to be put on the entity clock before the movement is relayed.

  Each packet gives one measurement: the entity clock when it arrived minus the client's time in it. That is the
  difference of the clocks plus how long the packet took, so the smallest one is the best. The offset
  follows a smaller measurement at once and otherwise rises by 1 ms a second, so that it also follows a client
  clock that runs slower than the server's. A measurement more than 10 s above it is a client clock that was set
  back, and is taken as it is.

  All times are uint32 milliseconds and wrap at 2^32.
  """

  import Bitwise

  @mask 0xFFFF_FFFF
  # Both designed: docs/design/designed-values.md, "Movement: the clock of a relayed player".
  @rise_every_ms 1_000
  @clock_set_back_ms 10_000

  @enforce_keys [:offset, :risen_at]
  defstruct [:offset, :risen_at]

  @typedoc "`offset` is added to a client time (uint32, wrapping); `risen_at` is the entity time it last rose at."
  @type t :: %__MODULE__{offset: non_neg_integer(), risen_at: non_neg_integer()}

  @doc "The clock after a packet with the client time `client_time` arrived at entity time `now`; nil before the first."
  @spec measure(t() | nil, non_neg_integer(), non_neg_integer()) :: t()
  def measure(nil, client_time, now),
    do: %__MODULE__{offset: now - client_time &&& @mask, risen_at: now}

  def measure(%__MODULE__{} = clock, client_time, now) do
    above = signed(now - client_time - clock.offset)

    if above <= 0 or above > @clock_set_back_ms,
      do: measure(nil, client_time, now),
      else: rise(clock, above, now)
  end

  @doc "A client time as entity time."
  @spec to_entity_time(t(), non_neg_integer()) :: non_neg_integer()
  def to_entity_time(%__MODULE__{offset: offset}, client_time), do: client_time + offset &&& @mask

  defp rise(clock, above, now) do
    steps = div(now - clock.risen_at &&& @mask, @rise_every_ms)

    %{
      clock
      | offset: clock.offset + min(steps, above) &&& @mask,
        risen_at: clock.risen_at + steps * @rise_every_ms &&& @mask
    }
  end

  defp signed(difference) do
    case difference &&& @mask do
      d when d >= 0x8000_0000 -> d - 0x1_0000_0000
      d -> d
    end
  end
end
