// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AccessControl} from
    "@openzeppelin/contracts@5.4.0/access/AccessControl.sol";
import {IERC20} from
    "@openzeppelin/contracts@5.4.0/token/ERC20/IERC20.sol";
import {SafeERC20} from
    "@openzeppelin/contracts@5.4.0/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from
    "@openzeppelin/contracts@5.4.0/utils/ReentrancyGuard.sol";

contract LetterOfCredit is AccessControl, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant IMPORTER_ROLE = keccak256("IMPORTER_ROLE");
    bytes32 public constant EXPORTER_ROLE = keccak256("EXPORTER_ROLE");
    bytes32 public constant ISSUING_BANK_ROLE = keccak256("ISSUING_BANK_ROLE");
    bytes32 public constant ADVISING_BANK_ROLE = keccak256("ADVISING_BANK_ROLE");

    uint8 public constant INVOICE = 0;
    uint8 public constant BILL_OF_LADING = 1;

    enum Status {
        None,       // 0
        Requested,  // 1
        Approved,   // 2
        Rejected,   // 3
        Funded,     // 4
        Submitted,  // 5
        Verified,   // 6
        Paid,       // 7
        Cancelled,  // 8
        Expired,    // 9
        Refunded    // 10
    }

    enum Decision {
        None,       // 0
        Pending,    // 1
        Accepted,   // 2
        Rejected    // 3
    }

    struct LC {
        address importer;
        address exporter;
        address issuingBank;
        address advisingBank;
        uint256 amount;
        uint256 deadline;
        bytes32 termsHash;
        Status status;
    }

    struct Document {
        bytes32 hash;
        uint256 version;
        Decision decision;
    }

    IERC20 public immutable token;
    uint256 public nextId = 1;

    mapping(uint256 => LC) private records;
    mapping(uint256 => uint256) public lockedAmount;
    mapping(uint256 => mapping(uint8 => Document)) private documents;

    event LCCreated(uint256 indexed id, address indexed importer);

    event LCReviewed(
        uint256 indexed id,
        address indexed issuingBank,
        Status status,
        bytes32 reasonHash
    );

    event LCFunded(
        uint256 indexed id,
        address indexed importer,
        uint256 amount
    );

    event DocumentSubmitted(
        uint256 indexed id,
        uint8 indexed docType,
        address indexed exporter,
        uint256 version,
        bytes32 hash
    );

    event DocumentReviewed(
        uint256 indexed id,
        uint8 indexed docType,
        address indexed advisingBank,
        uint256 version,
        bytes32 hash,
        Decision decision,
        bytes32 reasonHash
    );

    event LCVerified(uint256 indexed id);

    event LCPaid(
        uint256 indexed id,
        address indexed issuingBank,
        address indexed exporter,
        uint256 amount
    );

    event LCCancelled(uint256 indexed id, address indexed importer);
    event LCExpired(uint256 indexed id, address indexed caller);

    event LCRefunded(
        uint256 indexed id,
        address indexed importer,
        address indexed caller,
        uint256 amount
    );

    constructor(
        address token_,
        address importer_,
        address exporter_,
        address issuingBank_,
        address advisingBank_
    ) {
        require(token_.code.length > 0, "Invalid token address");
        require(
            importer_ != address(0) &&
            exporter_ != address(0) &&
            issuingBank_ != address(0) &&
            advisingBank_ != address(0),
            "Missing participant"
        );

        _checkDistinct(importer_, exporter_, issuingBank_, advisingBank_);

        token = IERC20(token_);

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(IMPORTER_ROLE, importer_);
        _grantRole(EXPORTER_ROLE, exporter_);
        _grantRole(ISSUING_BANK_ROLE, issuingBank_);
        _grantRole(ADVISING_BANK_ROLE, advisingBank_);
    }

    function createLC(
        address exporter,
        address issuingBank,
        address advisingBank,
        uint256 amount,
        uint256 deadline,
        bytes32 termsHash
    ) external onlyRole(IMPORTER_ROLE) returns (uint256 id) {
        require(hasRole(EXPORTER_ROLE, exporter), "Invalid exporter");
        require(hasRole(ISSUING_BANK_ROLE, issuingBank), "Invalid issuing bank");
        require(hasRole(ADVISING_BANK_ROLE, advisingBank), "Invalid advising bank");

        _checkDistinct(msg.sender, exporter, issuingBank, advisingBank);

        require(amount > 0, "Amount must be positive");
        require(deadline > block.timestamp, "Deadline must be in the future");
        require(termsHash != bytes32(0), "Missing terms hash");

        id = nextId++;
        records[id] = LC({
            importer: msg.sender,
            exporter: exporter,
            issuingBank: issuingBank,
            advisingBank: advisingBank,
            amount: amount,
            deadline: deadline,
            termsHash: termsHash,
            status: Status.Requested
        });

        emit LCCreated(id, msg.sender);
    }

    function approveLC(uint256 id) external onlyRole(ISSUING_BANK_ROLE) {
        _reviewLC(id, Status.Approved, bytes32(0));
    }

    function rejectLC(uint256 id, bytes32 reasonHash)
        external
        onlyRole(ISSUING_BANK_ROLE)
    {
        require(reasonHash != bytes32(0), "Missing reason hash");
        _reviewLC(id, Status.Rejected, reasonHash);
    }

    // Importer cấp quyền trên MockUSD rồi mới gọi fundLC.
    function fundLC(uint256 id)
        external
        onlyRole(IMPORTER_ROLE)
        nonReentrant
    {
        LC storage lc = _getLC(id);

        require(msg.sender == lc.importer, "Wrong importer");
        require(lc.status == Status.Approved, "LC is not approved");
        _checkBeforeDeadline(lc);

        uint256 amount = lc.amount;
        uint256 balanceBefore = token.balanceOf(address(this));

        lockedAmount[id] = amount;
        lc.status = Status.Funded;

        token.safeTransferFrom(msg.sender, address(this), amount);

        require(
            token.balanceOf(address(this)) == balanceBefore + amount,
            "Incorrect deposit amount"
        );

        emit LCFunded(id, msg.sender, amount);
    }

    // Hợp đồng lưu hash và phiên bản. Tệp PDF được lưu ngoài chuỗi.
    function submitDocument(uint256 id, uint8 docType, bytes32 hash)
        external
        onlyRole(EXPORTER_ROLE)
    {
        LC storage lc = _getLC(id);

        require(msg.sender == lc.exporter, "Wrong exporter");
        require(
            lc.status == Status.Funded || lc.status == Status.Submitted,
            "LC does not accept documents"
        );
        _checkBeforeDeadline(lc);
        _checkDocumentType(docType);
        require(hash != bytes32(0), "Missing document hash");

        Document storage document = documents[id][docType];
        require(
            document.decision == Decision.None ||
            document.decision == Decision.Rejected,
            "Document is pending or accepted"
        );

        document.hash = hash;
        document.version += 1;
        document.decision = Decision.Pending;

        if (
            documents[id][INVOICE].version != 0 &&
            documents[id][BILL_OF_LADING].version != 0
        ) {
            lc.status = Status.Submitted;
        }

        emit DocumentSubmitted(
            id,
            docType,
            msg.sender,
            document.version,
            hash
        );
    }

    function reviewDocument(
        uint256 id,
        uint8 docType,
        uint256 version,
        bytes32 hash,
        bool accepted,
        bytes32 reasonHash
    ) external onlyRole(ADVISING_BANK_ROLE) {
        LC storage lc = _getLC(id);

        require(msg.sender == lc.advisingBank, "Wrong advising bank");
        require(lc.status == Status.Submitted, "LC is not submitted");
        _checkBeforeDeadline(lc);
        _checkDocumentType(docType);

        Document storage document = documents[id][docType];
        require(document.decision == Decision.Pending, "Document is not pending");
        require(document.version == version && document.hash == hash, "Wrong document version or hash");

        if (!accepted) {
            require(reasonHash != bytes32(0), "Missing reason hash");
        }

        document.decision = accepted ? Decision.Accepted : Decision.Rejected;

        emit DocumentReviewed(
            id,
            docType,
            msg.sender,
            version,
            hash,
            document.decision,
            reasonHash
        );

        if (
            documents[id][INVOICE].decision == Decision.Accepted &&
            documents[id][BILL_OF_LADING].decision == Decision.Accepted
        ) {
            lc.status = Status.Verified;
            emit LCVerified(id);
        }
    }

    function releaseLC(uint256 id)
        external
        onlyRole(ISSUING_BANK_ROLE)
        nonReentrant
    {
        LC storage lc = _getLC(id);

        require(msg.sender == lc.issuingBank, "Wrong issuing bank");
        require(lc.status == Status.Verified, "LC is not verified");
        _checkBeforeDeadline(lc);

        uint256 amount = lockedAmount[id];
        require(amount > 0 && amount == lc.amount, "Invalid locked amount");

        lockedAmount[id] = 0;
        lc.status = Status.Paid;

        token.safeTransfer(lc.exporter, amount);
        emit LCPaid(id, msg.sender, lc.exporter, amount);
    }

    function cancelLC(uint256 id) external onlyRole(IMPORTER_ROLE) {
        LC storage lc = _getLC(id);

        require(msg.sender == lc.importer, "Wrong importer");
        require(
            lc.status == Status.Requested || lc.status == Status.Approved,
            "LC cannot be cancelled"
        );
        _checkBeforeDeadline(lc);

        lc.status = Status.Cancelled;
        emit LCCancelled(id, msg.sender);
    }

    // Bất kỳ ví nào cũng có thể kích hoạt xử lý hồ sơ đã đến hạn.
    function expireLC(uint256 id) external nonReentrant {
        LC storage lc = _getLC(id);

        require(block.timestamp >= lc.deadline, "LC has not expired");
        require(
            lc.status == Status.Requested ||
            lc.status == Status.Approved ||
            lc.status == Status.Funded ||
            lc.status == Status.Submitted ||
            lc.status == Status.Verified,
            "LC is already closed"
        );

        uint256 amount = lockedAmount[id];

        if (amount == 0) {
            lc.status = Status.Expired;
            emit LCExpired(id, msg.sender);
            return;
        }

        lockedAmount[id] = 0;
        lc.status = Status.Refunded;

        token.safeTransfer(lc.importer, amount);
        emit LCRefunded(id, lc.importer, msg.sender, amount);
    }

    function getLC(uint256 id) external view returns (LC memory) {
        return _getLC(id);
    }

    function getDocument(uint256 id, uint8 docType)
        external
        view
        returns (Document memory)
    {
        _getLC(id);
        _checkDocumentType(docType);
        return documents[id][docType];
    }

    function documentHash(uint256 id, uint8 docType)
        external
        view
        returns (bytes32)
    {
        _getLC(id);
        _checkDocumentType(docType);
        return documents[id][docType].hash;
    }

    function _reviewLC(uint256 id, Status decision, bytes32 reasonHash)
        private
    {
        LC storage lc = _getLC(id);

        require(msg.sender == lc.issuingBank, "Wrong issuing bank");
        require(lc.status == Status.Requested, "LC is not requested");
        _checkBeforeDeadline(lc);

        lc.status = decision;
        emit LCReviewed(id, msg.sender, decision, reasonHash);
    }

    function _getLC(uint256 id) private view returns (LC storage lc) {
        lc = records[id];
        require(lc.status != Status.None, "LC does not exist");
    }

    function _checkBeforeDeadline(LC storage lc) private view {
        require(block.timestamp < lc.deadline, "LC has expired");
    }

    function _checkDocumentType(uint8 docType) private pure {
        require(docType == INVOICE || docType == BILL_OF_LADING, "Invalid document type");
    }

    function _checkDistinct(
        address importer,
        address exporter,
        address issuingBank,
        address advisingBank
    ) private pure {
        require(
            importer != exporter &&
            importer != issuingBank &&
            importer != advisingBank &&
            exporter != issuingBank &&
            exporter != advisingBank &&
            issuingBank != advisingBank,
            "Use four distinct accounts"
        );
    }
}