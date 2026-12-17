# DirectX bindings

These files are unchanged copies from [Trame](https://github.com/sachahjkl/trame/tree/4d85751fbdb1a12aa0c94867fb329d32934c42b4/vendor/directx)
under the [MIT license](LICENSE). See [third-party notices](LICENSE.third-party)
for the original bindings.

Only the D3D12, DXGI and shared blob declarations are needed. The driver loads
compiled shaders and uses the system DLLs. It needs no shader compiler or SDK.
