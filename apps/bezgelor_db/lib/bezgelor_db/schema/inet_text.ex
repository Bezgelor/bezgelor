defmodule BezgelorDb.Schema.InetText do
  @moduledoc """
  An `inet` column read and written as text ("203.0.113.9", "2001:db8::1").

  Text that is no address is refused by `cast/1`, so a changeset names the field instead of the
  database driver raising.
  """
  use Ecto.Type

  @impl true
  def type, do: :inet

  @impl true
  def cast(address) when is_binary(address) do
    with {:ok, parsed} <- parse(address), do: {:ok, to_text(parsed)}
  end

  def cast(_address), do: :error

  @impl true
  def dump(address) when is_binary(address) do
    with {:ok, parsed} <- parse(address), do: {:ok, %Postgrex.INET{address: parsed}}
  end

  def dump(_address), do: :error

  @impl true
  def load(%Postgrex.INET{address: address}), do: {:ok, to_text(address)}
  def load(_value), do: :error

  defp parse(address) do
    with {:error, _reason} <- :inet.parse_strict_address(String.to_charlist(address)), do: :error
  end

  defp to_text(address), do: address |> :inet.ntoa() |> List.to_string()
end
