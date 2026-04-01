//
//  BluetoothDarwin.swift
//  PureSwift
//
//  Created by Alsey Coleman Miller on 3/25/18.
//  Copyright © 2018 PureSwift. All rights reserved.
//

import Foundation
import IOBluetooth
import CBluetoothDarwin
import BluetoothHCI

internal enum BluetoothDarwinRuntimeError: LocalizedError {
    case invalidRequestHandle

    var errorDescription: String? {
        switch self {
        case .invalidRequestHandle:
            return "BluetoothHCIRequestCreate returned an invalid request handle."
        }
    }
}

/// Returns event parameter data.
internal func HCISendRequest <Command: HCICommand> (command: Command,
                                                    commandParameterData: Data,
                                                    returnParameterData: inout Data,
                                                    timeout: HCICommandTimeout = .default) throws {
    
    let commandHeader = HCICommandHeader(command: command, parameterLength: UInt8(commandParameterData.count))
    let commandRawData = commandHeader.data + commandParameterData
    
    var request: BluetoothHCIRequestID = 0
    var error: CInt = 0
    
    error = BluetoothHCIRequestCreate(&request, CInt(timeout.rawValue), nil, 0)
    
    guard error == 0
        else { throw BluetoothDarwinError(errorCode: error) }

    guard request != 0
        else { throw BluetoothDarwinRuntimeError.invalidRequestHandle }

    defer {
        BluetoothHCIRequestDelete(request)
    }
    
    error = BluetoothHCISendRawCommand(request: request, commandData: commandRawData, returnParameter: &returnParameterData)
    
    guard error == 0
        else { throw BluetoothDarwinError.hciError(error) }
}

/// IOBluetoothHostController::SendRawHCICommand(unsigned int, char*, unsigned int, unsigned char*, unsigned int)
internal func BluetoothHCISendRawCommand(request: BluetoothHCIRequestID,
                                         commandData: Data,
                                         returnParameter outputData: inout Data) -> CInt {

    guard !commandData.isEmpty else {
        return -22 // EINVAL
    }

    guard request != 0 else {
        return -22 // EINVAL
    }
    
    var request = request
    let commandData = commandData as NSData
    var commandSize = commandData.length
    var returnParameterSize = outputData.count
    
    var dispatchParameters = IOBluetoothHCIDispatchParams()
    
    withUnsafePointer(to: &request, {
        dispatchParameters.args.0 = UInt64(uintptr_t(bitPattern: $0))
    })
    
    dispatchParameters.args.1 = UInt64(uintptr_t(bitPattern: commandData.bytes))
    
    withUnsafePointer(to: &commandSize, {
        dispatchParameters.args.2 = UInt64(uintptr_t(bitPattern: $0))
    })
    
    dispatchParameters.sizes.0 = UInt64(MemoryLayout<UInt32>.size) // sizeof(uint32);
    dispatchParameters.sizes.1 = UInt64(commandSize)
    dispatchParameters.sizes.2 = UInt64(MemoryLayout<uintptr_t>.size) // sizeof(uintptr_t);
    dispatchParameters.index = 0x000060c000000062 // Method ID

    if outputData.isEmpty {
        var scratch: UInt8 = 0
        return withUnsafeMutablePointer(to: &scratch) {
            BluetoothHCIDispatchUserClientRoutine(
                &dispatchParameters,
                $0,
                &returnParameterSize
            )
        }
    }

    return outputData.withUnsafeMutableBytes { rawBuffer in
        guard let baseAddress = rawBuffer.baseAddress else {
            return -22 // EINVAL
        }
        return BluetoothHCIDispatchUserClientRoutine(
            &dispatchParameters,
            baseAddress.assumingMemoryBound(to: UInt8.self),
            &returnParameterSize
        )
    }
}
