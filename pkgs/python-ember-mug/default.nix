{ lib, python3Packages, fetchPypi }:

python3Packages.buildPythonApplication rec {
  pname = "python-ember-mug";
  version = "1.3.3";
  pyproject = true;

  src = fetchPypi {
    pname = "python_ember_mug";
    inherit version;
    hash = "sha256-IVhYMcyDXGYKdAUhmsnhe0qqjAaaNoNog856M/rQL+s=";
  };

  postPatch = ''
    # `ember-mug set` never unlocks the mug before writing (upstream: sopelj/python-ember-mug#88).
    # Name and LED colour go through, but the target temperature is rejected and the connection
    # drops. The library has make_writable() for this.
    substituteInPlace ember_mug/cli/commands.py \
      --replace-fail $'        for attr, value in values:' \
                      $'        await mug.make_writable()\n        for attr, value in values:'

    # set_temperature_unit() compares a bare "C"/"F" with "°F", so it always writes Celsius and
    # then crashes on the enum. Add the degree sign first.
    substituteInPlace ember_mug/mug.py \
      --replace-fail $'        text_unit = unit.value if isinstance(unit, StrEnum) else unit' \
                      $'        if isinstance(unit, str) and unit.upper() in ("C", "F"):\n            unit = TemperatureUnit.FAHRENHEIT if unit.upper() == "F" else TemperatureUnit.CELSIUS\n        text_unit = unit.value if isinstance(unit, StrEnum) else unit'

    # find_device() only scans for advertisements, and a mug BlueZ is already connected to (it
    # reconnects by itself) doesn't send any: every call timed out after 30 s. Ask BlueZ for the
    # device first (bleak-retry-connector's get_device()) and scan only if it doesn't know it.
    # The cached name, manufacturer data and UUIDs go into the AdvertisementData: without them the
    # model reads as unknown, which drops "name" from the readable attributes.
    substituteInPlace ember_mug/scanner.py \
      --replace-fail $'from bleak import BleakScanner' \
                      $'from bleak import AdvertisementData, BleakScanner\nfrom bleak_retry_connector import get_device as get_known_device' \
      --replace-fail $'    if mac is not None:\n        mac = mac.lower()\n    async with BleakScanner(**build_scanner_kwargs(adapter)) as scanner:' \
                      $'    if mac is not None:\n        mac = mac.lower()\n        if known_device := await get_known_device(mac):\n            props = known_device.details.get("props", {}) if isinstance(known_device.details, dict) else {}\n            return known_device, AdvertisementData(\n                local_name=props.get("Name") or known_device.name,\n                manufacturer_data=props.get("ManufacturerData") or {},\n                service_data={},\n                service_uuids=props.get("UUIDs") or [],\n                tx_power=None,\n                rssi=getattr(known_device, "rssi", None) or -127,\n                platform_data=(),\n            )\n    async with BleakScanner(**build_scanner_kwargs(adapter)) as scanner:'

    # On a reused connection disconnect() can raise EOFError in dbus_fast. The values have been
    # read by then but not yet printed, so letting it through loses them. Log it and carry on.
    substituteInPlace ember_mug/mug.py \
      --replace-fail $'        if self._client and self._client.is_connected:\n            async with self._connect_lock:\n                await self.unsubscribe()\n                await self._client.disconnect()' \
                      $'        if self._client and self._client.is_connected:\n            async with self._connect_lock:\n                try:\n                    await self.unsubscribe()\n                    await self._client.disconnect()\n                except Exception:\n                    logger.debug("Ignoring error while disconnecting", exc_info=True)'
  '';

  build-system = with python3Packages; [ hatchling ];

  # upstream pins bleak<2.2.0; unstable ships 3.x.
  # drop when: python-ember-mug supports bleak 3.
  pythonRelaxDeps = [ "bleak" ];

  dependencies = with python3Packages; [
    bleak
    bleak-retry-connector
  ];

  pythonImportsCheck = [ "ember_mug" ];

  meta = {
    description = "CLI and library for controlling Ember smart mugs over Bluetooth";
    homepage = "https://github.com/sopelj/python-ember-mug";
    license = lib.licenses.mit;
    mainProgram = "ember-mug";
    platforms = lib.platforms.linux;
  };
}
