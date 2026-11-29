# TradeLC — Thư tín dụng trên Ethereum

TradeLC (P06) mô phỏng quy trình thư tín dụng (Letter of Credit, L/C). Importer mở L/C và ký quỹ bằng token thử nghiệm tUSD. Sau khi Advising Bank xác nhận hai chứng từ, Issuing Bank giải ngân cho Exporter. Kịch bản hoàn tiền dùng một L/C riêng đã ký quỹ và hết hạn.

## Thành phần

| Thành phần | Chức năng |
|---|---|
| `MockUSD.sol` | Token ERC-20 thử nghiệm. Chủ sở hữu gọi `mint` để cấp tUSD. |
| `LetterOfCredit.sol` | Quản lý vai trò, trạng thái L/C, ký quỹ, xác nhận chứng từ và thanh toán. |
| `web/` | Giao diện React, TypeScript, Vite và viem. Bản demo hỗ trợ kết nối MetaMask và mở L/C. Các bước còn lại có thể thực hiện trong Remix. |

Hợp đồng sử dụng Solidity và OpenZeppelin Contracts. Demo cục bộ chạy trên Remix VM – Osaka. Demo công khai sử dụng MetaMask và mạng thử nghiệm Sepolia.

## Triển khai bằng Remix

1. Mở và biên dịch `MockUSD.sol` và `LetterOfCredit.sol`.
2. Trong Deploy & Run Transactions, chọn **Remix VM – Osaka** để thử cục bộ hoặc **Browser Extension → MetaMask** với mạng **Sepolia** để ghi giao dịch công khai.
3. Deploy `MockUSD`. Điền địa chỉ ví quản lý token vào `admin`, rồi lưu địa chỉ hợp đồng được tạo.
4. Deploy `LetterOfCredit`. Điền địa chỉ `MockUSD` trên cùng mạng vào `token_` và địa chỉ ví cho bốn vai trò theo các tham số constructor. Trên Sepolia, sử dụng các ví MetaMask mà bạn có thể dùng để ký giao dịch.
5. Lưu hai địa chỉ hợp đồng và hash giao dịch triển khai. Khi mở lại một hợp đồng đang tồn tại trong Remix, dùng **Add Contract** với địa chỉ hợp đồng trên đúng mạng.

## Chạy demo 100 tUSD

| Bước | Ví ký | Thao tác |
|---|---|---|
| Mở L/C | Importer | Gọi `createLC` với địa chỉ các bên, `amount = 100000000000000000000`, hạn trong tương lai tính bằng Unix giây và `termsHash` dạng `bytes32`. Ghi ID từ log `LCCreated`. |
| Phê duyệt | Issuing Bank | Gọi `approveLC(id)`. |
| Chuẩn bị tUSD | Chủ sở hữu MockUSD và Importer | Chủ sở hữu gọi `mint` cho Importer nếu cần. Importer gọi `MockUSD.approve` với spender là địa chỉ `LetterOfCredit` và giá trị 100 tUSD theo đơn vị nhỏ nhất. |
| Ký quỹ | Importer | Gọi `fundLC(id)`, rồi dùng `getLC(id)` để kiểm tra trạng thái Funded. |
| Nộp chứng từ | Exporter | Gọi `submitDocument` hai lần, với loại `0` cho Invoice và `1` cho Bill of Lading. Dùng hash của từng tệp. |
| Xác nhận | Advising Bank | Đọc hash và version bằng `getDocument`, rồi gọi `reviewDocument` cho từng chứng từ. Kiểm tra trạng thái Verified trước khi giải ngân. |
| Giải ngân | Issuing Bank | Gọi `releaseLC(id)` và dùng `getLC(id)` để kiểm tra trạng thái Paid. |

Dùng cùng một ID từ lúc mở đến lúc giải ngân. Với kịch bản hoàn tiền, tạo L/C mới, phê duyệt, ký quỹ và chờ qua hạn. Gọi `expireLC` khi đủ điều kiện của hợp đồng, rồi kiểm tra trạng thái và log chuyển tUSD về Importer.

Ví dụ tính SHA-256 của PDF dùng trong lần demo Remix:

```bash
shasum -a 256 Invoice.pdf | awk '{print "0x" $1}'
shasum -a 256 BillOfLading.pdf | awk '{print "0x" $1}'
```

Giữ nguyên tệp sau khi tính hash. Hash chứng từ dùng để đối chiếu nội dung PDF. Transaction hash dùng để tra cứu giao dịch trên blockchain.

## Chạy giao diện web

Từ thư mục gốc của dự án, chạy:

```bash
cd web
npm install
npm run dev
```

Mở URL Vite in trong Terminal. Trong bản demo, điền địa chỉ `LetterOfCredit` trên Sepolia vào hằng `CONTRACT` trong `web/src/App.tsx`, sau đó mở MetaMask, chọn Sepolia và kết nối bằng ví Importer.

## Kiểm thử và minh chứng

- Hình 7 và 8 minh họa luồng duyệt chứng từ và giải ngân trên Remix VM.
- Hình 10 minh họa kịch bản hoàn tiền trên Remix VM.
- Hình 11 ghi nhận giao dịch triển khai `LetterOfCredit` trên Sepolia.
- Khi ghi kết quả kiểm thử, đối chiếu trạng thái với `getLC`, dữ liệu chứng từ với `getDocument`, và khoản chuyển tUSD với log `Transfer` hoặc số dư trước và sau giao dịch.

### Triển khai Sepolia

| Thông tin | Giá trị |
|---|---|
| Địa chỉ MockUSD | Bổ sung địa chỉ hợp đồng trên Sepolia |
| Địa chỉ LetterOfCredit | Bổ sung địa chỉ ở mục Contract Created của giao dịch triển khai |
| Giao dịch triển khai LetterOfCredit | Bổ sung link Sepolia Etherscan của Hình 11 |
| ID L/C demo trên Sepolia | Bổ sung ID từ log `LCCreated` |
| Giao dịch nghiệp vụ trên Sepolia | Bổ sung link các giao dịch đã xác nhận trong mục 4.2 của báo cáo |

Mở địa chỉ hợp đồng hoặc transaction hash trên [Sepolia Etherscan](https://sepolia.etherscan.io/) để đối chiếu thông tin.
