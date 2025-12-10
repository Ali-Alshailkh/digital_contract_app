// SPDX-License-Identifier: GPL-3.0
pragma solidity >=0.8.2 <0.9.0;


contract ProductsChain {

    struct Product {
        uint256 id;
        address owner;          
        address supplier;      
        address consumer;       
        string  metaHash;       
        uint256 price;          
        uint256 qty;            
        bool    approved;
        uint64  createdAt;
        uint64  updatedAt;
    }

    struct Transfer {
        uint256 productId;
        address from;
        address to;
        uint256 qty;
        uint256 paidAmount;
        uint256 timestamp;
        string  transferType;
        string  txReference;
    }

    // ========== STATE VARIABLES ==========
    
    uint256 public nextProductId;
    uint256 public nextTransferId;
    
    mapping(uint256 => Product) public products;
    mapping(uint256 => Transfer) public transfers;
    mapping(uint256 => uint256[]) public productTransfers;
    
    mapping(address => uint256[]) public producerProducts;
    mapping(address => uint256[]) public supplierProducts;
    mapping(address => uint256[]) public consumerProducts;
    
    mapping(bytes32 => bool) public usedTxReferences;
    mapping(address => uint256) public pendingWithdrawals;
    
    bool private locked;
    address public contractOwner;

    // ========== EVENTS ==========
    
    event ProductTransferred(uint256 indexed transferId, uint256 indexed productId, address indexed from, address to, uint256 qty, uint256 amount, string transferType, uint256 timestamp);
    event ProductAdded(uint256 indexed id, address indexed owner, string metaHash, uint256 price, uint256 qty, uint256 timestamp);
    event BalanceTransferred(address indexed from, address indexed to, uint256 amount, uint256 timestamp);
    event ProductUpdated(uint256 indexed productId, uint256 newQty, uint256 timestamp);
    event WithdrawalReady(address indexed account, uint256 amount);
    event Withdrawn(address indexed account, uint256 amount);
    event ContractUnpaused(address indexed by);
    event ContractPaused(address indexed by);

    // ========== CONSTRUCTOR ==========
    
    constructor() {
        contractOwner = msg.sender;
    }

    // ========== MODIFIERS ==========
    
    modifier noReentrant() {
        require(!locked, "No reentrancy allowed");
        locked = true;
        _;
        locked = false;
    }
    
    modifier onlyOwner() {
        require(msg.sender == contractOwner, "Only owner allowed");
        _;
    }
    
    modifier productExists(uint256 productId) {
        require(productId > 0 && productId <= nextProductId, "Product does not exist");
        require(products[productId].owner != address(0), "Product deleted");
        _;
    }

    modifier onlyProductOwner(uint256 productId) {
        require(products[productId].owner == msg.sender, "Only product owner allowed");
        _;
    }

    modifier validAddress(address _addr) {
        require(_addr != address(0), "Invalid: zero address");
        require(_addr != address(this), "Invalid: contract address");
        _;
    }

    modifier uniqueTxReference(string calldata txRef) {
        require(bytes(txRef).length > 0 && bytes(txRef).length <= 100, "Invalid txRef length");
        bytes32 txHash = keccak256(abi.encodePacked(txRef));
        require(!usedTxReferences[txHash], "TxRef already used");
        _;
    }


    function addProduct(
        string calldata metaHash, 
        uint256 price, 
        uint256 qty
    ) external validAddress(msg.sender)  returns (uint256) {
        require(qty > 0, "Quantity must be > 0");
        require(price > 0, "Price must be > 0");
        require(bytes(metaHash).length > 0 && bytes(metaHash).length <= 100, "Invalid metaHash length");

        uint256 id = ++nextProductId;

        products[id] = Product({
            id: id,
            owner: msg.sender,
            supplier: address(0),
            consumer: address(0),
            metaHash: metaHash,
            price: price,
            qty: qty,
            approved: true,
            createdAt: uint64(block.timestamp),
            updatedAt: uint64(block.timestamp)
        });

        producerProducts[msg.sender].push(id);
        emit ProductAdded(id, msg.sender, metaHash, price, qty, block.timestamp);
        
        return id;
    }

    function updateProductQty(
        uint256 productId, 
        uint256 newQty
    ) external productExists(productId) onlyProductOwner(productId)  {
        require(products[productId].supplier == address(0), "Product transferred to supplier");
        require(products[productId].consumer == address(0), "Product transferred to consumer");
        
        products[productId].qty = newQty;
        products[productId].updatedAt = uint64(block.timestamp);
        emit ProductUpdated(productId, newQty, block.timestamp);
    }

    function transferToSupplier(
        uint256 productId,
        uint256 qty,
        string calldata supplierTxRef
    ) 
        external 
        payable 
        noReentrant
        productExists(productId) 
        validAddress(msg.sender)
        uniqueTxReference(supplierTxRef)
        returns (uint256) 
    {
        Product storage product = products[productId];
        
        require(product.approved, "Product not approved");
        require(product.qty >= qty, "Insufficient quantity");
        require(qty > 0, "Quantity must be > 0");
        require(product.owner != msg.sender, "Cannot buy own product");
        
        require(qty <= type(uint256).max / product.price, "Price overflow");
        uint256 totalPrice = product.price * qty;
        require(msg.value >= totalPrice, "Insufficient payment");
        
        uint256 refund = msg.value - totalPrice;
        
        bytes32 txHash = keccak256(abi.encodePacked(supplierTxRef));
        usedTxReferences[txHash] = true;

        product.qty -= qty;
        product.updatedAt = uint64(block.timestamp);

        uint256 transferId = ++nextTransferId;
        transfers[transferId] = Transfer({
            productId: product.id,
            from: product.owner,
            to: msg.sender,
            qty: qty,
            paidAmount: totalPrice,
            timestamp: block.timestamp,
            transferType: "producer_to_supplier",
            txReference: supplierTxRef
        });

        productTransfers[product.id].push(transferId);

        uint256 newProductId = ++nextProductId;
        uint256 qty = qty;
        products[newProductId] = Product({
            id: newProductId,
            owner: product.owner,
            supplier: msg.sender,
            consumer: address(0),
            metaHash: product.metaHash,
            price: product.price,
            qty: qty,
            approved: true,
            createdAt: uint64(block.timestamp),
            updatedAt: uint64(block.timestamp)
        });

        supplierProducts[msg.sender].push(newProductId);

        pendingWithdrawals[product.owner] += totalPrice;
        emit WithdrawalReady(product.owner, totalPrice);

        if (refund > 0) {
            pendingWithdrawals[msg.sender] += refund;
            emit WithdrawalReady(msg.sender, refund);
        }

        emit ProductTransferred(transferId, product.id, product.owner, msg.sender, qty, totalPrice, "producer_to_supplier", block.timestamp);

        return newProductId;
    }

    // ========== CONSUMER FUNCTIONS ==========

    function transferToConsumer(
        uint256 productId,
        uint256 qty,
        string calldata consumerTxRef
    ) 
        external 
        payable 
        noReentrant
        productExists(productId) 
        validAddress(msg.sender)
        uniqueTxReference(consumerTxRef)
        returns (uint256) 
    {
        Product storage product = products[productId];
        
        require(product.supplier != address(0), "Not from supplier");
        require(product.supplier != msg.sender, "Cannot buy own product");
        require(product.qty >= qty, "Insufficient quantity");
        require(qty > 0, "Quantity must be > 0");
        
        require(qty <= type(uint256).max / product.price, "Price overflow");
        uint256 totalPrice = product.price * qty;
        require(msg.value >= totalPrice, "Insufficient payment");
        
        uint256 refund = msg.value - totalPrice;
        
        bytes32 txHash = keccak256(abi.encodePacked(consumerTxRef));
        usedTxReferences[txHash] = true;

        product.qty -= qty;
        product.updatedAt = uint64(block.timestamp);

        uint256 transferId = ++nextTransferId;
        transfers[transferId] = Transfer({
            productId:  product.id ,
            from: product.supplier,
            to: msg.sender,
            qty: qty,
            paidAmount: totalPrice,
            timestamp: block.timestamp,
            transferType: "supplier_to_consumer",
            txReference: consumerTxRef
        });

        productTransfers[product.id].push(transferId);

        uint256 newProductId = ++nextProductId;
        uint256 qty = qty;
        products[newProductId] = Product({
            id: newProductId,
            owner: product.owner,
            supplier: product.supplier,
            consumer: msg.sender,
            metaHash: product.metaHash,
            price: product.price,
            qty: qty,
            approved: true,
            createdAt: uint64(block.timestamp),
            updatedAt: uint64(block.timestamp)
        });

        consumerProducts[msg.sender].push(newProductId);

        pendingWithdrawals[product.supplier] += totalPrice;
        emit WithdrawalReady(product.supplier, totalPrice);

        if (refund > 0) {
            pendingWithdrawals[msg.sender] += refund;
            emit WithdrawalReady(msg.sender, refund);
        }

        emit ProductTransferred(transferId, product.id, product.supplier, msg.sender, qty, totalPrice, "supplier_to_consumer", block.timestamp);

        return newProductId;
    }

    function withdraw() external noReentrant validAddress(msg.sender) {
        uint256 amount = pendingWithdrawals[msg.sender];
        require(amount > 0, "No funds to withdraw");

        pendingWithdrawals[msg.sender] = 0;

        (bool success, ) = payable(msg.sender).call{value: amount}("");
        
        require(success, "Withdrawal failed");

        emit Withdrawn(msg.sender, amount);
    }

    function transferBalance(address receiver, uint256 amount) 
    external 
    payable 
    noReentrant  
    validAddress(receiver) 
    {
    require(msg.value >= amount, "Insufficient ETH sent");
    require(receiver != msg.sender, "Cannot transfer to yourself");
    
    pendingWithdrawals[receiver] += amount;
    
    // Refund excess
    if (msg.value > amount) {
        pendingWithdrawals[msg.sender] += (msg.value - amount);
    }
    
    emit BalanceTransferred(msg.sender, receiver, amount, block.timestamp);
}

// Add this event at top with other events

    function getPendingWithdrawal(address account) external view returns (uint256) {
        return pendingWithdrawals[account];
    }

    function getProduct(uint256 productId) external view productExists(productId) returns (Product memory) {
        return products[productId];
    }

    function getProductHistory(uint256 productId) external view productExists(productId) returns (Transfer[] memory) {
        uint256[] memory transferIds = productTransfers[productId];
        Transfer[] memory history = new Transfer[](transferIds.length);
        
        for (uint256 i = 0; i < transferIds.length; i++) {
            history[i] = transfers[transferIds[i]];
        }
        
        return history;
    }

    function getProducerProducts(address producer) external view returns (uint256[] memory) {
        return producerProducts[producer];
    }

    function getSupplierProducts(address supplier) external view returns (uint256[] memory) {
        return supplierProducts[supplier];
    }

    function getConsumerProducts(address consumer) external view returns (uint256[] memory) {
        return consumerProducts[consumer];
    }

    function getTotalProducts() external view returns (uint256) {
        return nextProductId;
    }

    function getTotalTransfers() external view returns (uint256) {
        return nextTransferId;
    }

    function verifyProduct(uint256 productId) 
        external 
        view 
        productExists(productId) 
        returns (
            bool isAuthentic,
            address originalProducer,
            address currentSupplier,
            address currentConsumer,
            uint256 transferCount,
            string memory metaHash
        ) 
    {
        Product memory product = products[productId];
        uint256[] memory transferIds = productTransfers[productId];
        
        return (
            product.approved,
            product.owner,
            product.supplier,
            product.consumer,
            transferIds.length,
            product.metaHash
        );
    }

    function getAvailableProducts(uint256 startId, uint256 limit) 
        external 
        view 
        returns (uint256[] memory) 
    {
        require(limit > 0 && limit <= 100, "Invalid limit");
        require(startId <= nextProductId, "Invalid start");
        
        uint256 count = 0;
        uint256 endId = startId + limit > nextProductId ? nextProductId : startId + limit;
        
        for (uint256 i = startId; i <= endId; i++) {
            if (products[i].approved && products[i].qty > 0 && products[i].owner != address(0)) {
                count++;
            }
        }
        
        uint256[] memory availableIds = new uint256[](count);
        uint256 index = 0;
        
        for (uint256 i = startId; i <= endId; i++) {
            if (products[i].approved && products[i].qty > 0 && products[i].owner != address(0)) {
                availableIds[index] = i;
                index++;
            }
        }
        
        return availableIds;
    }

    function isTxReferenceUsed(string calldata txRef) external view returns (bool) {
        bytes32 txHash = keccak256(abi.encodePacked(txRef));
        return usedTxReferences[txHash];
    }

    function getContractBalance() external view returns (uint256) {
        return address(this).balance;
    }

    // ========== EMERGENCY FUNCTIONS ==========
}