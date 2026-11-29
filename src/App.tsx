import { useState } from 'react'
import type { FormEvent } from 'react'
import {
  createPublicClient,
  createWalletClient,
  custom,
  isAddress,
  keccak256,
  parseAbi,
  parseEventLogs,
  parseUnits,
  stringToHex,
} from 'viem'
import { sepolia } from 'viem/chains'

const CONTRACT: string = ''

const abi = parseAbi([
  'function createLC(address exporter, address issuingBank, address advisingBank, uint256 amount, uint256 deadline, bytes32 termsHash) returns (uint256)',
  'event LCCreated(uint256 indexed id, address indexed importer)',
])

function getClients() {
  const provider = (window as Window & {
    ethereum?: Parameters<typeof custom>[0]
  }).ethereum

  if (!provider) throw new Error('Hãy mở giao diện bằng Chrome có MetaMask.')

  const transport = custom(provider)
  return {
    wallet: createWalletClient({ chain: sepolia, transport }),
    reader: createPublicClient({ chain: sepolia, transport }),
  }
}

export default function App() {
  const [account, setAccount] = useState('')
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<{
    id: string
    amount: string
    deadline: string
    terms: string
    tx: string
  }>()

  async function connect() {
    try {
      const [address] = await getClients().wallet.requestAddresses()
      if (!address) throw new Error('MetaMask chưa cấp quyền kết nối.')
      setAccount(address)
      setMessage('')
    } catch (error) {
      setMessage(error instanceof Error ? error.message : String(error))
    }
  }

  async function createLC(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    const read = (key: string) => String(form.get(key) ?? '').trim()

    setBusy(true)
    setMessage('')
    setResult(undefined)

    try {
      if (!isAddress(CONTRACT)) {
        throw new Error('Hãy điền địa chỉ LetterOfCredit trên Sepolia.')
      }

      const exporter = read('exporter')
      const issuingBank = read('issuingBank')
      const advisingBank = read('advisingBank')
      if (!isAddress(exporter) || !isAddress(issuingBank) || !isAddress(advisingBank)) {
        throw new Error('Hãy kiểm tra ba địa chỉ ví đối tác.')
      }

      const amount = read('amount')
      const terms = read('terms')
      const deadline = new Date(read('deadline'))
      if (!/^\d+(\.\d{1,18})?$/.test(amount)) {
        throw new Error('Hãy nhập số tiền như 100 hoặc 100.50.')
      }
      const units = parseUnits(amount, 18)
      if (units <= 0n || !terms || !(deadline.getTime() > Date.now())) {
        throw new Error('Hãy nhập số tiền dương, điều kiện L/C và hạn trong tương lai.')
      }

      const { wallet, reader } = getClients()
      if ((await wallet.getChainId()) !== sepolia.id) {
        throw new Error('Hãy chuyển MetaMask sang Sepolia.')
      }
      const [importer] = await wallet.getAddresses()
      if (!importer) throw new Error('Hãy kết nối ví Importer.')
      setAccount(importer)

      const { request } = await reader.simulateContract({
        address: CONTRACT,
        abi,
        functionName: 'createLC',
        account: importer,
        args: [
          exporter,
          issuingBank,
          advisingBank,
          units,
          BigInt(Math.floor(deadline.getTime() / 1000)),
          keccak256(stringToHex(terms)),
        ],
      })

      setMessage('Hãy xác nhận giao dịch trong MetaMask.')
      const tx = await wallet.writeContract(request)
      setMessage('Đang chờ Sepolia xác nhận…')
      const receipt = await reader.waitForTransactionReceipt({ hash: tx })
      if (receipt.status !== 'success') throw new Error(`Giao dịch thất bại: ${tx}`)

      const [created] = parseEventLogs({
        abi,
        eventName: 'LCCreated',
        logs: receipt.logs.filter(
          (log) => log.address.toLowerCase() === CONTRACT.toLowerCase(),
        ),
      })
      if (!created) throw new Error(`Giao dịch đã xác nhận. Tra cứu mã: ${tx}`)

      setResult({
        id: created.args.id.toString(),
        amount,
        deadline: deadline.toLocaleString('vi-VN'),
        terms,
        tx,
      })
      setMessage('')
    } catch (error) {
      setMessage(error instanceof Error ? error.message : String(error))
    } finally {
      setBusy(false)
    }
  }

  return (
    <main style={{ maxWidth: 680, margin: '32px auto', padding: 20, textAlign: 'left' }}>
      <h1>TradeLC</h1>
      <button type="button" onClick={connect} disabled={busy}>
        Kết nối MetaMask
      </button>
      {account && <p>Ví đang kết nối: <code>{account}</code></p>}

      <h2>Tạo yêu cầu mở L/C</h2>
      {!isAddress(CONTRACT) && <p>Đang xem trước. Chưa nhập địa chỉ hợp đồng Sepolia.</p>}

      <form onSubmit={createLC} style={{ display: 'grid', gap: 12 }}>
        <label>Exporter <input name="exporter" placeholder="0x…" required /></label>
        <label>Issuing Bank <input name="issuingBank" placeholder="0x…" required /></label>
        <label>Advising Bank <input name="advisingBank" placeholder="0x…" required /></label>
        <label>Số tiền (tUSD) <input name="amount" inputMode="decimal" defaultValue="100" required /></label>
        <label>Thời hạn <input name="deadline" type="datetime-local" required /></label>
        <label>Điều kiện L/C <textarea name="terms" required /></label>
        <button disabled={busy || !account || !isAddress(CONTRACT)}>
          {busy ? 'Đang xử lý…' : 'Tạo L/C'}
        </button>
      </form>

      {message && <p role="status">{message}</p>}
      {result && (
        <section>
          <h2>L/C #{result.id} · Requested</h2>
          <p>Số tiền: {result.amount} tUSD</p>
          <p>Thời hạn: {result.deadline}</p>
          <p>Điều kiện: {result.terms}</p>
          <a href={`https://sepolia.etherscan.io/tx/${result.tx}`} target="_blank" rel="noreferrer">
            Xem giao dịch trên Sepolia Etherscan
          </a>
        </section>
      )}
    </main>
  )
}