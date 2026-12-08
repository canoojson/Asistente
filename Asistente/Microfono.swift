//
//  Microfono.swift
//  Asistente
//
//

import AVFoundation
import CoreAudio

enum Microfono {
    static func usarIntegrado(en motor: AVAudioEngine){
        guard let dispositivo = buscarIntegrado() else {
            print("No encuentro el micrófono integrado, uso el del sistema")
            return
        }
        var id = dispositivo
        let estado: OSStatus = motor.inputNode.withAudioUnit { unidad in
            guard let unidad else { return noErr }
            return AudioUnitSetProperty(unidad, kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &id,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }
        if estado != noErr {
            print("No pude fijar el micrófono integrado (código \(estado))")
        }
    }
    
    private static func buscarIntegrado() -> AudioDeviceID?{ todosLosDispositivos().first { esIntegrado($0) && tieneEntrada($0)}
    }
    
    private static func todosLosDispositivos() -> [AudioDeviceID] {
        var direccion = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let sistema = AudioObjectID(kAudioObjectSystemObject)
        
        var tamano: UInt32 = 0
        
        guard AudioObjectGetPropertyDataSize(sistema, &direccion, 0, nil, &tamano) == noErr else { return [] }
        
        var ids = [AudioDeviceID](repeating: 0, count: Int(tamano) / MemoryLayout<AudioDeviceID>.size)
        
        guard AudioObjectGetPropertyData(sistema, &direccion, 0, nil, &tamano, &ids) == noErr else { return [] }
        
        return ids
    }
    
    private static func esIntegrado(_ id: AudioDeviceID) -> Bool{
        var direccion = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var tipo: UInt32 = 0
        var tamano = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &direccion, 0, nil, &tamano, &tipo) == noErr else { return false }
        return tipo == kAudioDeviceTransportTypeBuiltIn
    }
    private static func tieneEntrada(_ id: AudioDeviceID) -> Bool {
            var direccion = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var tamano: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &direccion, 0, nil, &tamano) == noErr else { return false }
            return tamano > 0
    }
}
