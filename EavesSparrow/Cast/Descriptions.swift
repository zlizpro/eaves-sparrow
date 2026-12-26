import Foundation

/// UPnP device/service description XML for the spike (clean-room, written from the
/// UPnP Device Architecture 1.0 / AVTransport:1 / RenderingControl:1 / ConnectionManager:1 specs).
enum DeviceXML {

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func description(name: String, uuid: String, nva: Bool = false) -> String {
        let n = escape(name)
        // NVA (哔哩必连): Bilibili TV expects Bilibili-branded header fields + the NirvanaControl
        // service in the description (mirrors Macast NVAHandler.build_description).
        let manufacturer = nva ? "Bilibili Inc." : AppIdentity.name
        let manufacturerURL = nva ? "https://bilibili.com/" : "https://github.com/zlizpro"
        let modelDescription = nva ? "云视听小电视" : "\(AppIdentity.name) DLNA MediaRenderer"
        // 与 tvbox-silicon / 云视听小电视 一致：手机端靠 Bilibili 字段 + NirvanaControl 识别
        let modelName = nva ? "BRAVIA 4K 2015" : AppIdentity.name
        let modelURL = nva ? "https://app.bilibili.com/" : "https://github.com/xfangfang/Macast"
        let serial = nva ? "1024" : "1"
        let modelNumber = nva ? "1024" : "0.8.1"
        let nvaHeader = nva ? """

            <X_brandName>ATV</X_brandName>
            <hostVersion>25</hostVersion>
            <ottVersion>105500</ottVersion>
            <channelName>master</channelName>
            <capability>255</capability>
        """ : ""
        let nvaService = nva ? """

              <service>
                <serviceType>urn:app-bilibili-com:service:NirvanaControl:3</serviceType>
                <serviceId>urn:app-bilibili-com:serviceId:NirvanaControl</serviceId>
                <SCPDURL>dlna/NirvanaControl.xml</SCPDURL>
                <controlURL>NirvanaControl/action</controlURL>
                <eventSubURL>NirvanaControl/event</eventSubURL>
              </service>
        """ : ""
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <root xmlns="urn:schemas-upnp-org:device-1-0" xmlns:dlna="urn:schemas-dlna-org:device-1-0">
          <specVersion><major>1</major><minor>0</minor></specVersion>
          <device>
            <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
            <friendlyName>\(n)</friendlyName>
            <manufacturer>\(manufacturer)</manufacturer>
            <manufacturerURL>\(manufacturerURL)</manufacturerURL>
            <modelDescription>\(modelDescription)</modelDescription>
            <modelName>\(modelName)</modelName>
            <modelNumber>\(modelNumber)</modelNumber>
            <modelURL>\(modelURL)</modelURL>
            <serialNumber>\(serial)</serialNumber>\(nvaHeader)
            <UDN>uuid:\(escape(uuid))</UDN>
            <dlna:X_DLNADOC>DMR-1.50</dlna:X_DLNADOC>\(nva ? "\n            <dlna:X_DLNACAP>playcontainer-1-0</dlna:X_DLNACAP>" : "")
            <serviceList>
              <service>
                <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
                <SCPDURL>/dlna/AVTransport.xml</SCPDURL>
                <controlURL>/AVTransport/action</controlURL>
                <eventSubURL>/AVTransport/event</eventSubURL>
              </service>
              <service>
                <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>
                <SCPDURL>/dlna/RenderingControl.xml</SCPDURL>
                <controlURL>/RenderingControl/action</controlURL>
                <eventSubURL>/RenderingControl/event</eventSubURL>
              </service>
              <service>
                <serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId>
                <SCPDURL>/dlna/ConnectionManager.xml</SCPDURL>
                <controlURL>/ConnectionManager/action</controlURL>
                <eventSubURL>/ConnectionManager/event</eventSubURL>
              </service>\(nvaService)
            </serviceList>
          </device>
        </root>
        """
    }

    /// SCPD for the NirvanaControl:3 service (NVA / 哔哩必连). Same action/state table as the
    /// Macast NVA plugin advertises, which the Bilibili TV app reads during discovery.
    static let nvaControlSCPD = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0">
      <specVersion>
        <major>1</major>
        <minor>0</minor>
      </specVersion>
      <actionList>
        <action>
          <name>GetAppInfo</name>
          <argumentList>
            <argument><name>PackageName</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_PackageName</relatedStateVariable></argument>
            <argument><name>AppKey</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_AppKey</relatedStateVariable></argument>
            <argument><name>Signature</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_Signature</relatedStateVariable></argument>
            <argument><name>CurrentSignedIn</name><direction>out</direction><relatedStateVariable>SignedIn</relatedStateVariable></argument>
          </argumentList>
        </action>
        <action>
          <name>LoginWithCode</name>
          <argumentList>
            <argument><name>Code</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedString</relatedStateVariable></argument>
          </argumentList>
        </action>
        <action>
          <name>PrepareForMirrorProjection</name>
          <argumentList>
            <argument><name>ScreenWidth</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ScreenResolution</relatedStateVariable></argument>
            <argument><name>ScreenHeight</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ScreenResolution</relatedStateVariable></argument>
            <argument><name>PushUrl</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedString</relatedStateVariable></argument>
          </argumentList>
        </action>
        <action>
          <name>SetDanmakuSwitch</name>
          <argumentList>
            <argument><name>DesiredSwitch</name><direction>in</direction><relatedStateVariable>DanmakuSwitch</relatedStateVariable></argument>
          </argumentList>
        </action>
        <action>
          <name>AppendDanmaku</name>
          <argumentList>
            <argument><name>Content</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedString</relatedStateVariable></argument>
            <argument><name>Size</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedInt</relatedStateVariable></argument>
            <argument><name>Type</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedInt</relatedStateVariable></argument>
            <argument><name>Color</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedInt</relatedStateVariable></argument>
            <argument><name>DanmakuId</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedString</relatedStateVariable></argument>
            <argument><name>Action</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedString</relatedStateVariable></argument>
          </argumentList>
        </action>
        <action>
          <name>GetPlayInfo</name>
          <argumentList>
            <argument><name>Params</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedString</relatedStateVariable></argument>
            <argument><name>Content</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedString</relatedStateVariable></argument>
          </argumentList>
        </action>
        <action>
          <name>GetAccountInfo</name>
          <argumentList>
            <argument><name>VipInfo</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedInt</relatedStateVariable></argument>
          </argumentList>
        </action>
        <action>
          <name>SwitchQuality</name>
          <argumentList>
            <argument><name>Qn</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_UnlimitedInt</relatedStateVariable></argument>
          </argumentList>
        </action>
      </actionList>
      <serviceStateTable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_UnlimitedString</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_PackageName</name><dataType>string</dataType><defaultValue>com.xiaodianshi.tv.yst</defaultValue></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_AppKey</name><dataType>string</dataType><defaultValue>0000000000000000</defaultValue></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_Signature</name><dataType>string</dataType><defaultValue>0000000000000000</defaultValue></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_UnlimitedInt</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_ScreenResolution</name><dataType>ui4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>SignedIn</name><dataType>boolean</dataType><defaultValue>1</defaultValue></stateVariable>
        <stateVariable sendEvents="no"><name>DanmakuSwitch</name><dataType>boolean</dataType></stateVariable>
      </serviceStateTable>
    </scpd>
    """

    // MARK: - SCPD (trimmed for the spike: discovery + description only)

    static let avTransportSCPD = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0">
      <specVersion><major>1</major><minor>0</minor></specVersion>
      <actionList>
        <action><name>SetAVTransportURI</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>CurrentURI</name><direction>in</direction><relatedStateVariable>AVTransportURI</relatedStateVariable></argument>
          <argument><name>CurrentURIMetaData</name><direction>in</direction><relatedStateVariable>AVTransportURIMetaData</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>SetNextAVTransportURI</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>NextURI</name><direction>in</direction><relatedStateVariable>NextAVTransportURI</relatedStateVariable></argument>
          <argument><name>NextURIMetaData</name><direction>in</direction><relatedStateVariable>NextAVTransportURIMetaData</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Play</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Speed</name><direction>in</direction><relatedStateVariable>TransportPlaySpeed</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Pause</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Stop</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Seek</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Unit</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_SeekMode</relatedStateVariable></argument>
          <argument><name>Target</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_SeekTarget</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetTransportInfo</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>CurrentTransportState</name><direction>out</direction><relatedStateVariable>TransportState</relatedStateVariable></argument>
          <argument><name>CurrentTransportStatus</name><direction>out</direction><relatedStateVariable>TransportStatus</relatedStateVariable></argument>
          <argument><name>CurrentSpeed</name><direction>out</direction><relatedStateVariable>TransportPlaySpeed</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetPositionInfo</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Track</name><direction>out</direction><relatedStateVariable>CurrentTrack</relatedStateVariable></argument>
          <argument><name>TrackDuration</name><direction>out</direction><relatedStateVariable>CurrentTrackDuration</relatedStateVariable></argument>
          <argument><name>TrackMetaData</name><direction>out</direction><relatedStateVariable>CurrentTrackMetaData</relatedStateVariable></argument>
          <argument><name>TrackURI</name><direction>out</direction><relatedStateVariable>CurrentTrackURI</relatedStateVariable></argument>
          <argument><name>RelTime</name><direction>out</direction><relatedStateVariable>RelativeTimePosition</relatedStateVariable></argument>
          <argument><name>AbsTime</name><direction>out</direction><relatedStateVariable>AbsoluteTimePosition</relatedStateVariable></argument>
          <argument><name>RelCount</name><direction>out</direction><relatedStateVariable>RelativeCounterPosition</relatedStateVariable></argument>
          <argument><name>AbsCount</name><direction>out</direction><relatedStateVariable>AbsoluteCounterPosition</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetMediaInfo</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>NrTracks</name><direction>out</direction><relatedStateVariable>NumberOfTracks</relatedStateVariable></argument>
          <argument><name>MediaDuration</name><direction>out</direction><relatedStateVariable>CurrentMediaDuration</relatedStateVariable></argument>
          <argument><name>CurrentURI</name><direction>out</direction><relatedStateVariable>AVTransportURI</relatedStateVariable></argument>
          <argument><name>CurrentURIMetaData</name><direction>out</direction><relatedStateVariable>AVTransportURIMetaData</relatedStateVariable></argument>
          <argument><name>NextURI</name><direction>out</direction><relatedStateVariable>NextAVTransportURI</relatedStateVariable></argument>
          <argument><name>NextURIMetaData</name><direction>out</direction><relatedStateVariable>NextAVTransportURIMetaData</relatedStateVariable></argument>
          <argument><name>PlayMedium</name><direction>out</direction><relatedStateVariable>PlaybackStorageMedium</relatedStateVariable></argument>
          <argument><name>RecordMedium</name><direction>out</direction><relatedStateVariable>RecordStorageMedium</relatedStateVariable></argument>
          <argument><name>WriteStatus</name><direction>out</direction><relatedStateVariable>RecordMediumWriteStatus</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetDeviceCapabilities</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>PlayMedia</name><direction>out</direction><relatedStateVariable>PossiblePlaybackStorageMedia</relatedStateVariable></argument>
          <argument><name>RecMedia</name><direction>out</direction><relatedStateVariable>PossibleRecordStorageMedia</relatedStateVariable></argument>
          <argument><name>RecQualityModes</name><direction>out</direction><relatedStateVariable>PossibleRecordQualityModes</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetTransportSettings</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>PlayMode</name><direction>out</direction><relatedStateVariable>CurrentPlayMode</relatedStateVariable></argument>
          <argument><name>RecQualityMode</name><direction>out</direction><relatedStateVariable>CurrentRecordQualityMode</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetCurrentTransportActions</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Actions</name><direction>out</direction><relatedStateVariable>CurrentTransportActions</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Next</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Previous</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>SetPlayMode</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>NewPlayMode</name><direction>in</direction><relatedStateVariable>CurrentPlayMode</relatedStateVariable></argument>
        </argumentList></action>
      </actionList>
      <serviceStateTable>
        <stateVariable sendEvents="no"><name>TransportState</name><dataType>string</dataType><allowedValueList><allowedValue>STOPPED</allowedValue><allowedValue>PLAYING</allowedValue><allowedValue>PAUSED_PLAYBACK</allowedValue><allowedValue>TRANSITIONING</allowedValue><allowedValue>NO_MEDIA_PRESENT</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>TransportStatus</name><dataType>string</dataType><allowedValueList><allowedValue>OK</allowedValue><allowedValue>ERROR_OCCURRED</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>TransportPlaySpeed</name><dataType>string</dataType><allowedValueList><allowedValue>1</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTransportActions</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>AVTransportURI</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>AVTransportURIMetaData</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>NextAVTransportURI</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>NextAVTransportURIMetaData</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTrack</name><dataType>ui4</dataType><allowedValueRange><minimum>0</minimum><maximum>1</maximum></allowedValueRange></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTrackDuration</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentMediaDuration</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTrackMetaData</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTrackURI</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>RelativeTimePosition</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>AbsoluteTimePosition</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>RelativeCounterPosition</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>AbsoluteCounterPosition</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>NumberOfTracks</name><dataType>ui4</dataType><allowedValueRange><minimum>0</minimum><maximum>1</maximum></allowedValueRange></stateVariable>
        <stateVariable sendEvents="no"><name>PlaybackStorageMedium</name><dataType>string</dataType><allowedValueList><allowedValue>NONE</allowedValue><allowedValue>NETWORK</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>RecordStorageMedium</name><dataType>string</dataType><allowedValueList><allowedValue>NOT_IMPLEMENTED</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>PossiblePlaybackStorageMedia</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>PossibleRecordStorageMedia</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentPlayMode</name><dataType>string</dataType><allowedValueList><allowedValue>NORMAL</allowedValue><allowedValue>REPEAT_ONE</allowedValue><allowedValue>REPEAT_ALL</allowedValue><allowedValue>SHUFFLE</allowedValue><allowedValue>SHUFFLE_NOREPEAT</allowedValue></allowedValueList><defaultValue>NORMAL</defaultValue></stateVariable>
        <stateVariable sendEvents="no"><name>RecordMediumWriteStatus</name><dataType>string</dataType><allowedValueList><allowedValue>NOT_IMPLEMENTED</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentRecordQualityMode</name><dataType>string</dataType><allowedValueList><allowedValue>NOT_IMPLEMENTED</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>PossibleRecordQualityModes</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_InstanceID</name><dataType>ui4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_SeekMode</name><dataType>string</dataType><allowedValueList><allowedValue>TRACK_NR</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_SeekTarget</name><dataType>string</dataType></stateVariable>
      </serviceStateTable>
    </scpd>
    """

    static let renderingControlSCPD = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0">
      <specVersion><major>1</major><minor>0</minor></specVersion>
      <actionList>
        <action><name>ListPresets</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>CurrentPresetNameList</name><direction>out</direction><relatedStateVariable>PresetNameList</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>SelectPreset</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>PresetName</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_PresetName</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetMute</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>CurrentMute</name><direction>out</direction><relatedStateVariable>Mute</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>SetMute</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>DesiredMute</name><direction>in</direction><relatedStateVariable>Mute</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetVolume</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>CurrentVolume</name><direction>out</direction><relatedStateVariable>Volume</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>SetVolume</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>DesiredVolume</name><direction>in</direction><relatedStateVariable>Volume</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetVolumeDB</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>CurrentVolume</name><direction>out</direction><relatedStateVariable>VolumeDB</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetVolumeDBRange</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>MinValue</name><direction>out</direction><relatedStateVariable>VolumeDB</relatedStateVariable></argument>
          <argument><name>MaxValue</name><direction>out</direction><relatedStateVariable>VolumeDB</relatedStateVariable></argument>
        </argumentList></action>
      </actionList>
      <serviceStateTable>
        <stateVariable sendEvents="yes"><name>PresetNameList</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>Mute</name><dataType>boolean</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>Volume</name><dataType>ui2</dataType><allowedValueRange><minimum>0</minimum><maximum>100</maximum></allowedValueRange></stateVariable>
        <stateVariable sendEvents="no"><name>VolumeDB</name><dataType>i2</dataType><allowedValueRange><minimum>-32767</minimum><maximum>32767</maximum></allowedValueRange></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_Channel</name><dataType>string</dataType><allowedValueList><allowedValue>Master</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_PresetName</name><dataType>string</dataType><allowedValueList><allowedValue>FactoryDefaults</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_InstanceID</name><dataType>ui4</dataType></stateVariable>
      </serviceStateTable>
    </scpd>
    """

    static let connectionManagerSCPD = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0">
      <specVersion><major>1</major><minor>0</minor></specVersion>
      <actionList>
        <action><name>GetProtocolInfo</name><argumentList>
          <argument><name>Source</name><direction>out</direction><relatedStateVariable>SourceProtocolInfo</relatedStateVariable></argument>
          <argument><name>Sink</name><direction>out</direction><relatedStateVariable>SinkProtocolInfo</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetCurrentConnectionIDs</name><argumentList>
          <argument><name>ConnectionIDs</name><direction>out</direction><relatedStateVariable>CurrentConnectionIDs</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetCurrentConnectionInfo</name><argumentList>
          <argument><name>ConnectionID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_ConnectionID</relatedStateVariable></argument>
          <argument><name>RcsID</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_RcsID</relatedStateVariable></argument>
          <argument><name>AVTransportID</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_AVTransportID</relatedStateVariable></argument>
          <argument><name>ProtocolInfo</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ProtocolInfo</relatedStateVariable></argument>
          <argument><name>PeerConnectionManager</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ConnectionManager</relatedStateVariable></argument>
          <argument><name>PeerConnectionID</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ConnectionID</relatedStateVariable></argument>
          <argument><name>Direction</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_Direction</relatedStateVariable></argument>
          <argument><name>Status</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ConnectionStatus</relatedStateVariable></argument>
        </argumentList></action>
      </actionList>
      <serviceStateTable>
        <stateVariable sendEvents="yes"><name>SourceProtocolInfo</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="yes"><name>SinkProtocolInfo</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="yes"><name>CurrentConnectionIDs</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_ConnectionStatus</name><dataType>string</dataType><allowedValueList><allowedValue>OK</allowedValue><allowedValue>ContentFormatMismatch</allowedValue><allowedValue>InsufficientBandwidth</allowedValue><allowedValue>UnreliableChannel</allowedValue><allowedValue>Unknown</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_ConnectionManager</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_Direction</name><dataType>string</dataType><allowedValueList><allowedValue>Input</allowedValue><allowedValue>Output</allowedValue></allowedValueList></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_ProtocolInfo</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_ConnectionID</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_AVTransportID</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_RcsID</name><dataType>i4</dataType></stateVariable>
      </serviceStateTable>
    </scpd>
    """
}
