#pragma once
#include "Scene.hpp"
#include <d3d11.h>
#include <d3dcompiler.h>
#include <wrl/client.h>
using Microsoft::WRL::ComPtr;
inline void check(HRESULT hr, const char *operation) {
  if (FAILED(hr)) {
    char buf[128];
    snprintf(buf, sizeof(buf), "%s failed (0x%08lX)", operation,
             (unsigned long)hr);
    throw std::runtime_error(buf);
  }
}
struct Resource {
  void *bytes;
  DWORD length;
  Resource(int id) {
    auto res = FindResourceW(nullptr, MAKEINTRESOURCEW(id), RT_RCDATA);
    if (!res)
      throw std::runtime_error("Missing built-in resource");
    length = SizeofResource(nullptr, res);
    bytes = LockResource(LoadResource(nullptr, res));
    if (!bytes)
      throw std::runtime_error("Cannot load built-in resource");
  }
};
class Renderer {
  ComPtr<ID3D11Device> device;
  ComPtr<ID3D11DeviceContext> ctx;
  ComPtr<ID3D11ComputeShader> shader;
  ComPtr<ID3D11ShaderResourceView> sky;
  ComPtr<ID3D11UnorderedAccessView> output;
  ComPtr<ID3D11Texture2D> target, staging;
  ComPtr<ID3D11Buffer> constants;
  int w = 0, h = 0;

public:
  bool software = false;
  std::vector<uint32_t> pixels;
  void init() {
    const D3D_FEATURE_LEVEL level = D3D_FEATURE_LEVEL_11_0;
    auto create = [&](D3D_DRIVER_TYPE type) {
      return D3D11CreateDevice(nullptr, type, nullptr, 0, &level, 1,
                               D3D11_SDK_VERSION,
                               device.ReleaseAndGetAddressOf(), nullptr,
                               ctx.ReleaseAndGetAddressOf());
    };
    if (FAILED(create(D3D_DRIVER_TYPE_HARDWARE))) {
      software = true;
      check(create(D3D_DRIVER_TYPE_WARP), "Direct3D 11 software device");
    }
    Resource code(102), art(101);
    ComPtr<ID3DBlob> blob, error;
    auto hr = D3DCompile(code.bytes, code.length, "Sky.hlsl", nullptr, nullptr,
                         "drawSky", "cs_5_0", D3DCOMPILE_OPTIMIZATION_LEVEL2, 0,
                         &blob, &error);
    if (FAILED(hr) && error)
      throw std::runtime_error((char *)error->GetBufferPointer());
    check(hr, "HLSL compilation");
    check(device->CreateComputeShader(blob->GetBufferPointer(),
                                      blob->GetBufferSize(), nullptr, &shader),
          "Compute shader");
    ctx->CSSetShader(shader.Get(), nullptr, 0);
    D3D11_TEXTURE2D_DESC t{};
    t.Width = 512;
    t.Height = 632;
    t.MipLevels = 1;
    t.ArraySize = 1;
    t.SampleDesc.Count = 1;
    t.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    t.Usage = D3D11_USAGE_IMMUTABLE;
    t.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    if (art.length != 512 * 632 * 4)
      throw std::runtime_error("Invalid star texture");
    D3D11_SUBRESOURCE_DATA data{art.bytes, 512 * 4, 0};
    ComPtr<ID3D11Texture2D> texture;
    check(device->CreateTexture2D(&t, &data, &texture), "Sky texture");
    check(device->CreateShaderResourceView(texture.Get(), nullptr, &sky),
          "Sky view");
    ctx->CSSetShaderResources(0, 1, sky.GetAddressOf());
    D3D11_BUFFER_DESC b{};
    b.ByteWidth = sizeof(astra::Frame);
    b.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    check(device->CreateBuffer(&b, nullptr, &constants), "Frame constants");
    ctx->CSSetConstantBuffers(0, 1, constants.GetAddressOf());
  }
  void render(const astra::Frame &frame) {
    if (w != int(frame[0].x) || h != int(frame[0].y)) {
      w = int(frame[0].x);
      h = int(frame[0].y);
      pixels.resize(w * h);
      D3D11_TEXTURE2D_DESC t{};
      t.Width = w;
      t.Height = h;
      t.ArraySize = 1;
      t.MipLevels = 1;
      t.SampleDesc.Count = 1;
      t.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
      t.BindFlags = D3D11_BIND_UNORDERED_ACCESS;
      check(
          device->CreateTexture2D(&t, nullptr, target.ReleaseAndGetAddressOf()),
          "Output texture");
      check(device->CreateUnorderedAccessView(target.Get(), nullptr,
                                              output.ReleaseAndGetAddressOf()),
            "Output view");
      t.BindFlags = 0;
      t.Usage = D3D11_USAGE_STAGING;
      t.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
      check(device->CreateTexture2D(&t, nullptr,
                                    staging.ReleaseAndGetAddressOf()),
            "Readback");
    }
    ctx->UpdateSubresource(constants.Get(), 0, nullptr, frame.data(), 0, 0);
    ctx->CSSetUnorderedAccessViews(0, 1, output.GetAddressOf(), nullptr);
    ctx->Dispatch((w + 7) / 8, (h + 7) / 8, 1);
    ID3D11UnorderedAccessView *nullView = nullptr;
    ctx->CSSetUnorderedAccessViews(0, 1, &nullView, nullptr);
    ctx->CopyResource(staging.Get(), target.Get());
    D3D11_MAPPED_SUBRESOURCE map{};
    check(ctx->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &map), "GPU readback");
    for (int i = 0; i < h; i++)
      memcpy(pixels.data() + i * w, (char *)map.pData + map.RowPitch * i,
             w * 4);
    ctx->Unmap(staging.Get(), 0);
  }
};
