// SPDX-License-Identifier: MIT
pragma solidity ^0.8.25;

import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract MaliciousStablecoin is ERC20 {
    constructor() ERC20("Malicious USD", "mUSD") { }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }

    function transfer(address to, uint256 amount) public override returns (bool) {
        _transfer(_msgSender(), to, amount - 1);
        return true;
    }
}

/// @dev Test-only token that short-pays transferFrom to verify exact inbound accounting.
contract ShortTransferFromStablecoin is ERC20 {
    constructor() ERC20("Short Transfer USD", "sUSD") { }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address account, uint256 amount) external {
        _mint(account, amount);
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        _spendAllowance(from, _msgSender(), amount);
        _transfer(from, to, amount - 1);
        return true;
    }
}

