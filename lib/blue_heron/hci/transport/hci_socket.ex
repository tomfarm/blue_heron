# SPDX-FileCopyrightText: 2026 The BlueHeron contributors
#
# SPDX-License-Identifier: Apache-2.0
#
defmodule BlueHeron.HCI.Transport.HCISocket do
  @moduledoc """
  HCI transport over a Linux Bluetooth HCI user channel socket.

  For controllers that the kernel already drives as `hciN` (SMD, SDIO, USB).
  The user channel gives this process exclusive access to the controller, so
  the device has to be down (`hciconfig hciN down`), and no `bluetoothd` may
  hold it. Packets carry the same one-byte H4 type prefix as on a UART.

      config :blue_heron,
        transport: [module: BlueHeron.HCI.Transport.HCISocket, device: 0]
  """
  use GenServer

  @af_bluetooth 31
  @btproto_hci 1
  @hci_channel_user 1

  @hci_command_packet 0x01
  @hci_acl_packet 0x02

  def start_link(args), do: GenServer.start_link(__MODULE__, args)

  @doc "Send binary HCI data"
  @spec send_command(GenServer.server(), binary()) :: :ok | {:error, term()}
  def send_command(pid, command) when is_binary(command) do
    GenServer.call(pid, {:send, <<@hci_command_packet, command::binary>>})
  end

  @doc "Send binary ACL data"
  @spec send_acl(GenServer.server(), binary()) :: :ok | {:error, term()}
  def send_acl(pid, acl) when is_binary(acl) do
    GenServer.call(pid, {:send, <<@hci_acl_packet, acl::binary>>})
  end

  @doc "A socket keeps no partial frames, so there is nothing to flush"
  @spec flush(GenServer.server()) :: :ok
  def flush(_pid), do: :ok

  @impl GenServer
  def init(args) do
    device = Keyword.get(args, :device, 0)
    addr = %{family: @af_bluetooth, addr: <<device::little-16, @hci_channel_user::little-16>>}

    with {:ok, socket} <- :socket.open(@af_bluetooth, :raw, @btproto_hci),
         :ok <- bind(socket, addr) do
      send(self(), :recv)
      {:ok, %{socket: socket}}
    end
  end

  defp bind(socket, addr) do
    case :socket.bind(socket, addr) do
      :ok ->
        :ok

      {:error, reason} ->
        :socket.close(socket)
        {:error, {:bind, reason}}
    end
  end

  @impl GenServer
  def handle_call({:send, packet}, _from, %{socket: socket} = state) do
    {:reply, :socket.send(socket, packet), state}
  end

  @impl GenServer
  def handle_info(:recv, state), do: {:noreply, recv(state)}

  def handle_info({:"$socket", socket, :select, _handle}, %{socket: socket} = state) do
    {:noreply, recv(state)}
  end

  # Each read returns one whole packet, type byte included.
  defp recv(%{socket: socket} = state) do
    case :socket.recv(socket, 0, :nowait) do
      {:ok, packet} ->
        _ = BlueHeron.HCI.Transport.transport_data(packet)
        recv(state)

      {:select, _select_info} ->
        state
    end
  end
end
