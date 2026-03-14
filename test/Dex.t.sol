// SPDX-License-Identifier: MIT

pragma solidity ^0.8.24;

import {Test} from "../lib/forge-std/src/Test.sol";
import {console} from "../lib/forge-std/src/console.sol";

import {
    MockEthTokenContract,
    MockUsdtTokenContract,
    VRFDex
} from "../src/Dex.sol";

// import {MockSupraRouter} from "../src/MockVrf.sol";

contract DexTest is Test {
    MockEthTokenContract public mockEthTokenContract;
    MockUsdtTokenContract public mockUsdtTokenContract;
    VRFDex public vrfDex;

    // MockSupraRouter public mockSupraRouter;
    address routerAddress = 0x7e0EA6e335EDA42f4c256246f62c6c3DCf4d4908;
    address depositAddress = 0x7e0EA6e335EDA42f4c256246f62c6c3DCf4d4908;
    function setUp() public {
        mockEthTokenContract = new MockEthTokenContract();
        mockUsdtTokenContract = new MockUsdtTokenContract();
        // mockSupraRouter = new MockSupraRouter();
        vrfDex = new VRFDex(
            address(mockEthTokenContract),
            address(mockUsdtTokenContract),
            address(routerAddress),
            address(depositAddress)
        );
    }

    function test_createLiquidityPool() public {
        address liquidityProvider = 0xD79a0889091D0c2a29A4Dc2f395a0108c69820Cf;
        vm.startPrank(liquidityProvider);

        // creating liquidity pool
        vrfDex.createLiquidityPool(1000, 2000000);
        uint256 k_constantProduct = vrfDex.constantProduct();
        assertEq(k_constantProduct, 2000000000);
        vm.stopPrank();
    }

    function test_addLiquidity() public {
        address liquidityProvider = 0xD79a0889091D0c2a29A4Dc2f395a0108c69820Cf;
        test_createLiquidityPool();
        vm.startPrank(liquidityProvider);
        vrfDex.addLiquidity(1, 2000);
        uint256 k_constantProduct = vrfDex.constantProduct();
        assertEq(k_constantProduct, 2004002000);
        vm.stopPrank();
    }

    function test_removeLiquidity() public {
        address LiquidityProvider = 0xD79a0889091D0c2a29A4Dc2f395a0108c69820Cf;
        test_createLiquidityPool();
        vm.startPrank(LiquidityProvider);

        // console.log("MockEth balance", vrfDex.getEthBalance());
        // console.log("MockUsdt balance", vrfDex.getUsdtBalance());
        uint256 k_constantPro = vrfDex.constantProduct();

        assertEq(k_constantPro, 2000000000);
        console.log(vrfDex.getTotalLP());
        // assertEq(vrfDex.getTotalLP(), 100);

        vrfDex.removeLiquidity(1);
        uint256 k_constantProduct = vrfDex.constantProduct();

        assertEq(k_constantProduct, 1960200000);
        console.log(vrfDex.getTotalLP());

        uint256 LPTokens = vrfDex.liquidityProviderShare(LiquidityProvider);
        console.log("LP tokens of the liquidity provider is", LPTokens);
        vm.stopPrank();
    }

    function test_submitOrder() public {
        // address liquidityProvider = 0xD79a0889091D0c2a29A4Dc2f395a0108c69820Cf;
        address trader = 0x04c1A796D9049ce70c2B4A188Ae441c4c619983c;
        test_createLiquidityPool();
        vm.startPrank(trader);
        console.log("Current cycle:", vrfDex.getCycle());
        vrfDex.submitOrder(1, 1, 1900);
        console.log("cycle after order:", vrfDex.getCycle());

        vm.stopPrank();
    }
}
