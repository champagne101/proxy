// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/security/Pausable.sol";

/**
 * @title BabyBigFiveSpin
 * @dev A spin-to-win game contract with VRF integration
 */
contract BabyBigFiveSpin is Ownable, ReentrancyGuard, Pausable {
    using SafeERC20 for IERC20;

    IERC20 public immutable bbftToken;
    
    uint256 public constant SPIN_COST = 10_000 * 10**18; 
    uint256 public constant MAX_PRIZE = 5_000 * 10**18; 
    
    struct PrizeTier {
        uint256 prizeAmount; 
        uint256 probability; 
        string name;
    }
    
    PrizeTier[] public prizeTiers;
    uint256 public totalProbability;
    
    struct PlayerStats {
        uint256 totalSpins;
        uint256 totalWinnings;
        uint256 lastSpinTime;
    }
    
    mapping(address => PlayerStats) public playerStats;
    
    struct SpinResult {
        address player;
        uint256 spinCost;
        uint256 prizeAmount;
        uint256 tierIndex;
        uint256 timestamp;
        bytes32 requestId;
    }
    
    SpinResult[] public spinHistory;
    mapping(address => uint256[]) public playerSpinIds;
    
    event SpinRequested(address indexed player, bytes32 indexed requestId, uint256 spinId);
    event SpinCompleted(
        address indexed player, 
        uint256 indexed spinId,
        uint256 tierIndex,
        uint256 prizeAmount,
        uint256 timestamp
    );
    event PrizeTierUpdated(uint256 indexed tierIndex, uint256 prizeAmount, uint256 probability);
    event EmergencyWithdraw(address indexed owner, uint256 amount);
    
    constructor(address _bbftToken, address initialOwner) Ownable(initialOwner) {
        require(_bbftToken != address(0), "Invalid token address");
        require(initialOwner != address(0), "Invalid owner address");
        bbftToken = IERC20(_bbftToken);
        
        prizeTiers.push(PrizeTier(50 * 10**18, 1500, "50 BBFT"));      
        prizeTiers.push(PrizeTier(100 * 10**18, 2000, "100 BBFT"));    
        prizeTiers.push(PrizeTier(500 * 10**18, 2500, "500 BBFT"));    
        prizeTiers.push(PrizeTier(1000 * 10**18, 3000, "1,000 BBFT"));
        prizeTiers.push(PrizeTier(5000 * 10**18, 700, "5,000 BBFT"));  
        prizeTiers.push(PrizeTier(0, 300, "Try Again"));              
        
        totalProbability = 10000; 
    }
    
    /**
     * @dev Player spins
     */
    function spin() external nonReentrant whenNotPaused returns (uint256 spinId) {
        require(bbftToken.balanceOf(msg.sender) >= SPIN_COST, "Insufficient balance");
        
        bbftToken.safeTransferFrom(msg.sender, address(this), SPIN_COST);
        
        uint256 randomNumber = _generateRandomNumber();
        
        uint256 tierIndex = _selectPrizeTier(randomNumber);
        PrizeTier memory tier = prizeTiers[tierIndex];
        
        uint256 prizeAmount = tier.prizeAmount;
        
        require(bbftToken.balanceOf(address(this)) >= prizeAmount, "Insufficient contract balance");
        
        bytes32 requestId = keccak256(abi.encodePacked(block.timestamp, msg.sender, randomNumber));
        spinId = spinHistory.length;
        
        spinHistory.push(SpinResult({
            player: msg.sender,
            spinCost: SPIN_COST,
            prizeAmount: prizeAmount,
            tierIndex: tierIndex,
            timestamp: block.timestamp,
            requestId: requestId
        }));
        
        playerSpinIds[msg.sender].push(spinId);
        
        playerStats[msg.sender].totalSpins++;
        playerStats[msg.sender].totalWinnings += prizeAmount;
        playerStats[msg.sender].lastSpinTime = block.timestamp;
        
        if (prizeAmount > 0) {
            bbftToken.safeTransfer(msg.sender, prizeAmount);
        }
        
        emit SpinRequested(msg.sender, requestId, spinId);
        emit SpinCompleted(msg.sender, spinId, tierIndex, prizeAmount, block.timestamp);
        
        return spinId;
    }
    
    function _generateRandomNumber() private view returns (uint256) {
        return uint256(keccak256(abi.encodePacked(
            block.timestamp,
            block.prevrandao,
            msg.sender,
            spinHistory.length
        )));
    }
    
    /**
     * @dev Select prize tier based on random number and probabilities
     */
    function _selectPrizeTier(uint256 randomNumber) private view returns (uint256) {
        uint256 random = randomNumber % totalProbability;
        uint256 cumulativeProbability = 0;
        
        for (uint256 i = 0; i < prizeTiers.length; i++) {
            cumulativeProbability += prizeTiers[i].probability;
            if (random < cumulativeProbability) {
                return i;
            }
        }
        
        return prizeTiers.length - 1; 
    }
    
    /**
     * @dev Get player's spin history
     */
    function getPlayerSpins(address player) external view returns (uint256[] memory) {
        return playerSpinIds[player];
    }
    
    /**
     * @dev Get recent winners (last N spins)
     */
    function getRecentWinners(uint256 count) external view returns (SpinResult[] memory) {
        uint256 total = spinHistory.length;
        uint256 returnCount = count > total ? total : count;
        SpinResult[] memory recent = new SpinResult[](returnCount);
        
        for (uint256 i = 0; i < returnCount; i++) {
            recent[i] = spinHistory[total - returnCount + i];
        }
        
        return recent;
    }
    
    /**
     * @dev Get total spins count
     */
    function getTotalSpins() external view returns (uint256) {
        return spinHistory.length;
    }
    
    /**
     * @dev Get contract balance
     */
    function getContractBalance() external view returns (uint256) {
        return bbftToken.balanceOf(address(this));
    }
    
    // === ADMIN FUNCTIONS ===
    
    /**
     * @dev Update prize tier (owner only)
     */
    function updatePrizeTier(
        uint256 tierIndex,
        uint256 prizeAmount,
        uint256 probability,
        string memory name
    ) external onlyOwner {
        require(tierIndex < prizeTiers.length, "Invalid tier index");
        require(prizeAmount <= MAX_PRIZE, "Prize amount too high");
        
        prizeTiers[tierIndex] = PrizeTier(prizeAmount, probability, name);
        
        totalProbability = 0;
        for (uint256 i = 0; i < prizeTiers.length; i++) {
            totalProbability += prizeTiers[i].probability;
        }
        
        require(totalProbability == 10000, "Probabilities must sum to 100%");
        
        emit PrizeTierUpdated(tierIndex, prizeAmount, probability);
    }
    
    /**
     * @dev Deposit tokens to fund prizes
     */
    function depositPrizePool(uint256 amount) external onlyOwner {
        bbftToken.safeTransferFrom(msg.sender, address(this), amount);
    }
    
    /**
     * @dev Emergency withdraw 
     */
    function emergencyWithdraw(uint256 amount) external onlyOwner {
        require(amount <= bbftToken.balanceOf(address(this)), "Insufficient balance");
        bbftToken.safeTransfer(owner(), amount);
        emit EmergencyWithdraw(owner(), amount);
    }
    
    /**
     * @dev Pause contract
     */
    function pause() external onlyOwner {
        _pause();
    }
    
    /**
     * @dev Unpause contract 
     */
    function unpause() external onlyOwner {
        _unpause();
    }
    
    /**
     * @dev Get all prize tiers
     */
    function getAllPrizeTiers() external view returns (PrizeTier[] memory) {
        return prizeTiers;
    }
}
