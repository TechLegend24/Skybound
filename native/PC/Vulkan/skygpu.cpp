// Vulkan behind skygpu.h.
//
// How it is kept simple and quick:
// - Every picture rests in the layout for being read, and is taken out of it only inside a pass. So no list of commands needs to know of another.
// - New pictures and their contents wait in one queue, and go to the chip at the head of the next list handed in.
// - What a shader reads is pushed straight into the commands, so there are no sets to keep track of.
// - Buffers are memory that both sides see, as on a Mac. On chips built into the processor that costs nothing.
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include "skygpu.h"
#include <algorithm>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#else
#include <dlfcn.h>
#endif

#define INSTANCE_CALLS(X) X(DestroyInstance) X(EnumeratePhysicalDevices) X(GetPhysicalDeviceProperties2) X(GetPhysicalDeviceFeatures2) X(GetPhysicalDeviceMemoryProperties) \
    X(GetPhysicalDeviceQueueFamilyProperties) X(EnumerateDeviceExtensionProperties) X(CreateDevice) X(GetDeviceProcAddr) X(GetPhysicalDeviceFormatProperties)
#define DEVICE_CALLS(X) X(GetDeviceQueue) X(AllocateMemory) X(FreeMemory) X(MapMemory) X(CreateBuffer) X(DestroyBuffer) X(GetBufferMemoryRequirements) X(BindBufferMemory) \
    X(CreateImage) X(DestroyImage) X(GetImageMemoryRequirements) X(BindImageMemory) X(CreateImageView) X(DestroyImageView) X(CreateSampler) X(CreateDescriptorSetLayout) X(DestroyDescriptorSetLayout) \
    X(CreatePipelineLayout) X(DestroyPipelineLayout) X(CreateShaderModule) X(DestroyShaderModule) X(CreateGraphicsPipelines) X(CreateComputePipelines) X(DestroyPipeline) X(CreatePipelineCache) \
    X(CreateDescriptorPool) X(DestroyDescriptorPool) X(AllocateDescriptorSets) X(CreateCommandPool) X(ResetCommandPool) X(AllocateCommandBuffers) X(BeginCommandBuffer) X(EndCommandBuffer) \
    X(CreateFence) X(ResetFences) X(WaitForFences) X(QueueSubmit2) X(CmdPipelineBarrier2) X(CmdBeginRendering) X(CmdEndRendering) X(CmdBindPipeline) X(CmdBindDescriptorSets) X(CmdPushDescriptorSetKHR) \
    X(CmdSetViewport) X(CmdSetScissor) X(CmdSetCullMode) X(CmdSetFrontFace) X(CmdSetPrimitiveTopology) X(CmdSetDepthTestEnable) X(CmdSetDepthWriteEnable) X(CmdSetDepthCompareOp) \
    X(CmdDraw) X(CmdDrawIndexed) X(CmdBindIndexBuffer) X(CmdDispatch) X(CmdCopyBufferToImage) X(CmdCopyImage) X(CmdCopyImageToBuffer) X(CmdBlitImage) \
    X(CreateQueryPool) X(CmdResetQueryPool) X(CmdWriteTimestamp2) X(GetQueryPoolResults)
#define SCREEN_CALLS(X) X(DestroySurfaceKHR) X(GetPhysicalDeviceSurfaceSupportKHR) X(GetPhysicalDeviceSurfaceCapabilitiesKHR) X(GetPhysicalDeviceSurfaceFormatsKHR)
#define SWAP_CALLS(X) X(CreateSwapchainKHR) X(DestroySwapchainKHR) X(GetSwapchainImagesKHR) X(AcquireNextImageKHR) X(QueuePresentKHR) X(CreateSemaphore) X(DeviceWaitIdle)
#define X(n) static PFN_vk##n vk##n;
SCREEN_CALLS(X) SWAP_CALLS(X)
INSTANCE_CALLS(X) DEVICE_CALLS(X)
#undef X

namespace {
VkInstance instance; VkPhysicalDevice chip; VkDevice device; VkQueue queue; uint32_t family; VkPipelineCache cache;
VkPhysicalDeviceProperties2 about{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2}; VkPhysicalDeviceMemoryProperties kinds;
bool clamps, steep_ok; std::mutex queue_lock;

std::vector<const char *> wanted; uint64_t (*make_surface)(void *, void *); void *surface_user; VkSurfaceKHR surface;
struct Screen { VkSwapchainKHR chain = VK_NULL_HANDLE; VkFormat format = VK_FORMAT_B8G8R8A8_UNORM; VkColorSpaceKHR space{}; VkExtent2D size{}; int asked_w = 0, asked_h = 0; std::vector<VkImage> images; std::vector<VkSemaphore> done; bool stale = true; } screen;
void say(char *why, size_t room, const char *form, ...) { va_list a; va_start(a, form); vsnprintf(why, room, form, a); va_end(a); }
VkFormat form(int f) {
    static const VkFormat all[] = {VK_FORMAT_UNDEFINED, VK_FORMAT_R8_UNORM, VK_FORMAT_R8G8B8A8_UNORM, VK_FORMAT_R8G8B8A8_SRGB, VK_FORMAT_B8G8R8A8_UNORM, VK_FORMAT_R16G16_SFLOAT, VK_FORMAT_R16G16B16A16_SFLOAT,
        VK_FORMAT_B10G11R11_UFLOAT_PACK32, VK_FORMAT_R32_SFLOAT, VK_FORMAT_BC4_UNORM_BLOCK, VK_FORMAT_BC7_UNORM_BLOCK, VK_FORMAT_BC7_SRGB_BLOCK, VK_FORMAT_D16_UNORM, VK_FORMAT_D32_SFLOAT, VK_FORMAT_A2B10G10R10_UNORM_PACK32};
    return all[f];
}
int block_bytes(int f) { static const int all[] = {0, 1, 4, 4, 4, 4, 8, 4, 4, 8, 16, 16, 2, 4, 4}; return all[f]; }
int block_side(int f) { return f >= 9 && f <= 11 ? 4 : 1; }
bool deep(int f) { return f >= 12; }

// ---- memory, handed out in pieces of large blocks -----------------------------------
struct Block { VkDeviceMemory memory; VkDeviceSize size; char *mapped; std::map<VkDeviceSize, VkDeviceSize> gaps; }; // gaps: start and length
struct Piece { Block *block = nullptr; VkDeviceSize at = 0, size = 0; };
std::mutex memory_lock; std::map<std::pair<uint32_t, bool>, std::vector<std::unique_ptr<Block>>> blocks; // by kind of memory, with pictures kept apart from buffers

int kind_of(uint32_t allowed, VkMemoryPropertyFlags must, VkMemoryPropertyFlags wish) {
    for (VkMemoryPropertyFlags want : {must | wish, must}) for (uint32_t i = 0; i < kinds.memoryTypeCount; i++) if ((allowed >> i & 1) && (kinds.memoryTypes[i].propertyFlags & want) == want) return (int)i;
    return -1;
}
bool take(const VkMemoryRequirements &r, VkMemoryPropertyFlags must, VkMemoryPropertyFlags wish, bool picture, Piece &out) {
    int kind = kind_of(r.memoryTypeBits, must, wish); if (kind < 0) return false;
    std::lock_guard<std::mutex> hold(memory_lock); auto &list = blocks[{(uint32_t)kind, picture}];
    for (auto &b : list) for (auto g = b->gaps.begin(); g != b->gaps.end(); ++g) {
        VkDeviceSize at = (g->first + r.alignment - 1) / r.alignment * r.alignment, end = g->first + g->second;
        if (at + r.size > end) continue;
        VkDeviceSize from = g->first; b->gaps.erase(g); if (at > from) b->gaps[from] = at - from; if (end > at + r.size) b->gaps[at + r.size] = end - at - r.size;
        out = {b.get(), at, r.size}; return true;
    }
    auto b = std::make_unique<Block>(); b->size = std::max<VkDeviceSize>(r.size, 64 << 20); b->mapped = nullptr;
    VkMemoryAllocateInfo a{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO}; a.allocationSize = b->size; a.memoryTypeIndex = (uint32_t)kind;
    if (vkAllocateMemory(device, &a, nullptr, &b->memory)) { a.allocationSize = b->size = r.size; if (vkAllocateMemory(device, &a, nullptr, &b->memory)) return false; }
    if (must & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) { void *p; if (vkMapMemory(device, b->memory, 0, VK_WHOLE_SIZE, 0, &p)) { vkFreeMemory(device, b->memory, nullptr); return false; } b->mapped = (char *)p; }
    if (b->size > r.size) b->gaps[r.size] = b->size - r.size;
    out = {b.get(), 0, r.size}; list.push_back(std::move(b)); return true;
}
void give(Piece &p) {
    if (!p.block) return;
    std::lock_guard<std::mutex> hold(memory_lock); auto &g = p.block->gaps; auto i = g.emplace(p.at, p.size).first, n = std::next(i);
    if (n != g.end() && i->first + i->second == n->first) { i->second += n->second; g.erase(n); }
    if (i != g.begin()) { auto b = std::prev(i); if (b->first + b->second == i->first) { b->second += i->second; g.erase(i); i = b; } }
    if (i->second == p.block->size) for (auto &l : blocks) for (auto b = l.second.begin(); b != l.second.end(); ++b) if (b->get() == p.block) { // empty. One is kept for what comes next
        if (l.second.size() > 1) { vkFreeMemory(device, p.block->memory, nullptr); l.second.erase(b); } p.block = nullptr; return; }
    p.block = nullptr;
}
} // namespace

struct sky_buffer { VkBuffer buffer; Piece piece; size_t length; };
struct sky_texture { VkImage image; VkImageView view, draw; Piece piece; int format, width, height, depth, sizes, samples; bool solid, passing; uint64_t carrier = 0; }; // carrier: the last list that brought it something
struct sky_pipeline { VkPipeline pipeline = VK_NULL_HANDLE, clamped = VK_NULL_HANDLE; VkPipelineLayout layout = VK_NULL_HANDLE; VkDescriptorSetLayout sets[3] = {}; VkDescriptorPool pool = VK_NULL_HANDLE;
    VkDescriptorSet samplers[2] = {}; std::vector<std::pair<int, sky_slot>> slots; bool compute = false; };

namespace {
struct Bound { VkDescriptorBufferInfo buffer{}; sky_texture *texture = nullptr; bool changed = true; };
struct Chunk { sky_buffer *buffer; size_t used; };
struct Waiting { sky_texture *to; sky_buffer *from; VkBufferImageCopy where; }; // from: nothing if it is only new
std::mutex waiting_lock; std::vector<Waiting> waiting;
uint64_t lists = 0; std::map<uint64_t, std::vector<sky_texture *>> flying; // lists that are out, each with the pictures to let go of when it is back. Under queue_lock
std::mutex spare_lock; std::vector<sky_list *> spare; std::vector<Chunk> chunks;
sky_texture *none2D, *none3D; sky_buffer *nothing;
constexpr size_t CHUNK = 1 << 18; constexpr int SLOTS = 16;

const VkImageLayout REST = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, UNKNOWN = VK_IMAGE_LAYOUT_UNDEFINED;
const VkPipelineStageFlags2 READERS = VK_PIPELINE_STAGE_2_VERTEX_SHADER_BIT | VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT | VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT;
const VkPipelineStageFlags2 DEPTHS = VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT, COLORS = VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT;
VkImageAspectFlags part(const sky_texture *t) { return deep(t->format) ? VK_IMAGE_ASPECT_DEPTH_BIT : VK_IMAGE_ASPECT_COLOR_BIT; }
struct Barriers {
    std::vector<VkImageMemoryBarrier2> all;
    void add(sky_texture *t, VkImageLayout from, VkImageLayout to, VkPipelineStageFlags2 s0, VkAccessFlags2 a0, VkPipelineStageFlags2 s1, VkAccessFlags2 a1, int size = 0, int sizes = -1) {
        VkImageMemoryBarrier2 b{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2}; b.srcStageMask = s0; b.srcAccessMask = a0; b.dstStageMask = s1; b.dstAccessMask = a1; b.oldLayout = from; b.newLayout = to;
        b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED; b.image = t->image; b.subresourceRange = {part(t), (uint32_t)size, sizes < 0 ? VK_REMAINING_MIP_LEVELS : (uint32_t)sizes, 0, 1}; all.push_back(b);
    }
    void go(VkCommandBuffer c) { if (all.empty()) return; VkDependencyInfo d{VK_STRUCTURE_TYPE_DEPENDENCY_INFO}; d.imageMemoryBarrierCount = (uint32_t)all.size(); d.pImageMemoryBarriers = all.data(); vkCmdPipelineBarrier2(c, &d); all.clear(); }
};
} // namespace

struct sky_list {
    VkCommandPool pool; VkCommandBuffer head, body; VkFence fence; VkQueryPool clock; bool sent = false; uint64_t number = 0;
    sky_pipeline *now = nullptr, *bound = nullptr; bool clamp = false, clamp_bound = false, strip_bound = false, topology_known = false; Bound state[2][2][SLOTS]; // by stage, then buffers and pictures
    VkSemaphore got = VK_NULL_HANDLE; int shown = -1; // the window's picture this list draws to, if any
    std::vector<Chunk> bytes; std::vector<sky_buffer *> staging; std::vector<sky_target> colors; sky_target depth; bool has_depth = false; std::vector<sky_texture *> written;
    void fresh() { now = bound = nullptr; clamp = clamp_bound = topology_known = false; for (auto &s : state) for (auto &k : s) for (auto &b : k) b = Bound(); }
};

void sky_window(const char *const *needed, int count, uint64_t (*make)(void *, void *), void *user) { wanted.assign(needed, needed + count); make_surface = make; surface_user = user; }

const char *sky_name(void) { return about.properties.deviceName; }

bool sky_open(char *why, size_t room) {
    static bool opened = false; if (opened) return true;
#ifdef _WIN32
    HMODULE lib = LoadLibraryA("vulkan-1.dll"); auto first = lib ? (PFN_vkGetInstanceProcAddr)(void *)GetProcAddress(lib, "vkGetInstanceProcAddr") : nullptr;
#else
    void *lib = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL); auto first = lib ? (PFN_vkGetInstanceProcAddr)dlsym(lib, "vkGetInstanceProcAddr") : nullptr;
#endif
    if (!first) { say(why, room, "Vulkan is not installed. It comes with the graphics driver."); return false; }
    auto make = (PFN_vkCreateInstance)first(nullptr, "vkCreateInstance");
    VkApplicationInfo app{VK_STRUCTURE_TYPE_APPLICATION_INFO}; app.pApplicationName = "Skybound"; app.apiVersion = VK_API_VERSION_1_3;
    VkInstanceCreateInfo ic{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO}; ic.pApplicationInfo = &app;
    const char *check = "VK_LAYER_KHRONOS_validation"; if (getenv("SKYBOUND_CHECK")) { ic.enabledLayerCount = 1; ic.ppEnabledLayerNames = &check; } // reports misuse on the terminal
    ic.enabledExtensionCount = (uint32_t)wanted.size(); ic.ppEnabledExtensionNames = wanted.data();
    VkResult made = make(&ic, nullptr, &instance); if (made) { say(why, room, "Vulkan would not start (%d).", made); return false; }
#define X(n) vk##n = (PFN_vk##n)first(instance, "vk" #n);
    INSTANCE_CALLS(X)
    if (make_surface) { SCREEN_CALLS(X) }
#undef X
    if (make_surface) { surface = (VkSurfaceKHR)make_surface(instance, surface_user); if (!surface) { say(why, room, "The window could not be prepared for drawing."); return false; } }
    uint32_t n = 0; vkEnumeratePhysicalDevices(instance, &n, nullptr); std::vector<VkPhysicalDevice> all(n); vkEnumeratePhysicalDevices(instance, &n, all.data());
    int best = -1; std::string lacks = "no graphics chip was found";
    for (auto c : all) {
        VkPhysicalDeviceProperties2 p{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2}; vkGetPhysicalDeviceProperties2(c, &p); std::string name = p.properties.deviceName;
        if (p.properties.apiVersion < VK_API_VERSION_1_3) { lacks = name + " has no Vulkan 1.3"; continue; }
        uint32_t m = 0; vkEnumerateDeviceExtensionProperties(c, nullptr, &m, nullptr); std::vector<VkExtensionProperties> ext(m); vkEnumerateDeviceExtensionProperties(c, nullptr, &m, ext.data());
        if (std::none_of(ext.begin(), ext.end(), [](auto &e) { return !strcmp(e.extensionName, VK_KHR_PUSH_DESCRIPTOR_EXTENSION_NAME); })) { lacks = name + " cannot push descriptors"; continue; }
        VkPhysicalDeviceVulkan12Features f12{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES}; VkPhysicalDeviceFeatures2 f{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &f12}; vkGetPhysicalDeviceFeatures2(c, &f);
        if (!f12.scalarBlockLayout || !f12.storageBuffer8BitAccess || !f12.shaderInt8 || !f.features.textureCompressionBC) { lacks = name + " lacks a feature the game needs"; continue; }
        uint32_t q = 0; vkGetPhysicalDeviceQueueFamilyProperties(c, &q, nullptr); std::vector<VkQueueFamilyProperties> fam(q); vkGetPhysicalDeviceQueueFamilyProperties(c, &q, fam.data());
        uint32_t i = 0; while (i < q && (fam[i].queueFlags & (VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT)) != (VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT)) i++; if (i == q) continue;
        if (surface) { VkBool32 shows = VK_FALSE; vkGetPhysicalDeviceSurfaceSupportKHR(c, i, surface, &shows); if (!shows) { lacks = name + " cannot draw to this window"; continue; } }
        int score = p.properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU ? 3 : p.properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU ? 2 : p.properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU ? 1 : 0;
        if (score > best) { best = score; chip = c; family = i; about = p; about.pNext = nullptr; clamps = f.features.depthClamp; steep_ok = f.features.samplerAnisotropy; }
    }
    if (best < 0) { say(why, room, "%s.", lacks.c_str()); return false; }
    vkGetPhysicalDeviceMemoryProperties(chip, &kinds);
    float one = 1; VkDeviceQueueCreateInfo qc{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO}; qc.queueFamilyIndex = family; qc.queueCount = 1; qc.pQueuePriorities = &one;
    VkPhysicalDeviceVulkan13Features f13{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES}; f13.dynamicRendering = f13.synchronization2 = VK_TRUE; f13.shaderDemoteToHelperInvocation = VK_TRUE;
    VkPhysicalDeviceVulkan12Features f12{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, &f13}; f12.scalarBlockLayout = f12.storageBuffer8BitAccess = f12.shaderInt8 = VK_TRUE;
    VkPhysicalDeviceFeatures2 f{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &f12}; f.features.textureCompressionBC = VK_TRUE; f.features.depthClamp = clamps; f.features.samplerAnisotropy = steep_ok; 
    VkPhysicalDeviceFeatures2 has{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2}; vkGetPhysicalDeviceFeatures2(chip, &has); f.features.alphaToOne = has.features.alphaToOne;
    f.features.shaderStorageImageWriteWithoutFormat = VK_TRUE; f.features.independentBlend = has.features.independentBlend;
    const char *ext[] = {VK_KHR_PUSH_DESCRIPTOR_EXTENSION_NAME, VK_KHR_SWAPCHAIN_EXTENSION_NAME}; VkDeviceCreateInfo dc{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &f}; dc.queueCreateInfoCount = 1; dc.pQueueCreateInfos = &qc; dc.enabledExtensionCount = surface ? 2 : 1; dc.ppEnabledExtensionNames = ext;
    made = vkCreateDevice(chip, &dc, nullptr, &device); if (made) { device = VK_NULL_HANDLE; say(why, room, "%s would not start (%d).", sky_name(), made); return false; }
#define X(n) vk##n = (PFN_vk##n)vkGetDeviceProcAddr(device, "vk" #n); if (!vk##n) { say(why, room, "The graphics driver lacks vk" #n "."); return false; }
    DEVICE_CALLS(X)
    if (surface) { SWAP_CALLS(X) }
#undef X
    vkGetDeviceQueue(device, family, 0, &queue);
    VkPipelineCacheCreateInfo pc{VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO}; vkCreatePipelineCache(device, &pc, nullptr, &cache);
    nothing = sky_buffer_make(65536); uint32_t clear = 0; none2D = sky_texture_make(SKY_2D, 2, 1, 1, 1, 1, 1, SKY_READ, false); none3D = sky_texture_make(SKY_3D, 2, 1, 1, 1, 1, 1, SKY_READ, false);
    if (!nothing || !none2D || !none3D) { say(why, room, "There is no graphics memory left."); return false; }
    memset(sky_buffer_memory(nothing), 0, 65536); sky_texture_fill(none2D, 0, 0, 0, 1, 1, &clear, 4);
    return opened = true;
}

// ---- buffers and pictures -----------------------------------------------------------
sky_buffer *sky_buffer_make(size_t length) {
    auto b = std::make_unique<sky_buffer>(); b->length = std::max<size_t>(length, 4);
    VkBufferCreateInfo c{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO}; c.size = (b->length + 3) & ~(size_t)3;
    c.usage = VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_INDEX_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT;
    if (vkCreateBuffer(device, &c, nullptr, &b->buffer)) return nullptr;
    VkMemoryRequirements r; vkGetBufferMemoryRequirements(device, b->buffer, &r);
    if (!take(r, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, false, b->piece)) { vkDestroyBuffer(device, b->buffer, nullptr); return nullptr; }
    vkBindBufferMemory(device, b->buffer, b->piece.block->memory, b->piece.at); return b.release();
}
void *sky_buffer_memory(sky_buffer *b) { return b->piece.block->mapped + b->piece.at; }
void sky_buffer_free(sky_buffer *b) { if (!b) return; vkDestroyBuffer(device, b->buffer, nullptr); give(b->piece); delete b; }

sky_texture *sky_texture_make(int kind, int format, int w, int h, int d, int sizes, int samples, int usage, bool passing) {
    auto t = std::make_unique<sky_texture>(); t->format = format; t->width = w; t->height = h; t->depth = d; t->sizes = sizes; t->samples = samples; t->solid = kind == SKY_3D; t->passing = passing; t->draw = VK_NULL_HANDLE;
    VkImageCreateInfo c{VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO}; c.imageType = t->solid ? VK_IMAGE_TYPE_3D : VK_IMAGE_TYPE_2D; c.format = form(format); c.extent = {(uint32_t)w, (uint32_t)h, (uint32_t)d}; c.mipLevels = (uint32_t)sizes;
    c.arrayLayers = 1; c.samples = (VkSampleCountFlagBits)samples; c.tiling = VK_IMAGE_TILING_OPTIMAL;
    if (usage & SKY_DRAW) c.usage |= deep(format) ? VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT : VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
    if (passing) c.usage |= VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT; else c.usage |= VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    if (usage & SKY_WRITE) c.usage |= VK_IMAGE_USAGE_STORAGE_BIT;
    if (vkCreateImage(device, &c, nullptr, &t->image)) return nullptr;
    VkMemoryRequirements r; vkGetImageMemoryRequirements(device, t->image, &r);
    if (!take(r, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, passing ? VK_MEMORY_PROPERTY_LAZILY_ALLOCATED_BIT : 0, true, t->piece)) { vkDestroyImage(device, t->image, nullptr); return nullptr; }
    vkBindImageMemory(device, t->image, t->piece.block->memory, t->piece.at);
    VkImageViewCreateInfo v{VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO}; v.image = t->image; v.viewType = t->solid ? VK_IMAGE_VIEW_TYPE_3D : VK_IMAGE_VIEW_TYPE_2D; v.format = c.format; v.subresourceRange = {part(t.get()), 0, (uint32_t)sizes, 0, 1};
    vkCreateImageView(device, &v, nullptr, &t->view); if (sizes > 1 && usage & (SKY_DRAW | SKY_WRITE)) { v.subresourceRange.levelCount = 1; vkCreateImageView(device, &v, nullptr, &t->draw); }
    if (!passing) { std::lock_guard<std::mutex> hold(waiting_lock); waiting.push_back({t.get(), nullptr, {}}); }
    return t.release();
}
void sky_texture_fill(sky_texture *t, int size, int x, int y, int w, int h, const void *from, size_t row) {
    int side = block_side(t->format), across = (w + side - 1) / side, down = (h + side - 1) / side; size_t line = (size_t)across * block_bytes(t->format);
    sky_buffer *b = sky_buffer_make(line * down); if (!b) return; char *to = (char *)sky_buffer_memory(b);
    for (int i = 0; i < down; i++) memcpy(to + i * line, (const char *)from + i * row, line);
    VkBufferImageCopy c{}; c.imageSubresource = {part(t), (uint32_t)size, 0, 1}; c.imageOffset = {x, y, 0}; c.imageExtent = {(uint32_t)w, (uint32_t)h, 1};
    std::lock_guard<std::mutex> hold(waiting_lock); waiting.push_back({t, b, c});
}
static void gone(sky_texture *t);
void sky_texture_free(sky_texture *t) {
    if (!t) return;
    std::lock_guard<std::mutex> one(queue_lock);
    { std::lock_guard<std::mutex> hold(waiting_lock); waiting.erase(std::remove_if(waiting.begin(), waiting.end(), [t](Waiting &w) { if (w.to != t) return false; sky_buffer_free(w.from); return true; }), waiting.end()); }
    { auto f = flying.find(t->carrier); if (f != flying.end()) { f->second.push_back(t); return; } } // its first contents are still on their way
    gone(t);
}
static void gone(sky_texture *t) {
    vkDestroyImageView(device, t->view, nullptr); if (t->draw) vkDestroyImageView(device, t->draw, nullptr); vkDestroyImage(device, t->image, nullptr); give(t->piece); delete t;
}

// ---- pipelines ----------------------------------------------------------------------
static VkSampler sampler(const sky_sampler &s) { // there are only a few kinds, each made once
    static std::mutex lock; static std::vector<std::pair<sky_sampler, VkSampler>> made; std::lock_guard<std::mutex> hold(lock);
    for (auto &m : made) if (m.first.repeat_x == s.repeat_x && m.first.repeat_y == s.repeat_y && m.first.smooth_sizes == s.smooth_sizes && m.first.compares == s.compares && m.first.steep == s.steep) return m.second;
    VkSamplerCreateInfo c{VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO}; c.magFilter = c.minFilter = VK_FILTER_LINEAR; c.mipmapMode = s.smooth_sizes ? VK_SAMPLER_MIPMAP_MODE_LINEAR : VK_SAMPLER_MIPMAP_MODE_NEAREST;
    c.addressModeU = s.repeat_x ? VK_SAMPLER_ADDRESS_MODE_REPEAT : VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE; c.addressModeV = c.addressModeW = s.repeat_y ? VK_SAMPLER_ADDRESS_MODE_REPEAT : VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    c.maxLod = s.smooth_sizes ? VK_LOD_CLAMP_NONE : 0.25f; // without a filter for sizes Metal uses only the largest
    c.compareEnable = s.compares; c.compareOp = VK_COMPARE_OP_LESS_OR_EQUAL; c.anisotropyEnable = steep_ok && s.steep > 1; c.maxAnisotropy = std::min(s.steep, about.properties.limits.maxSamplerAnisotropy);
    VkSampler x = VK_NULL_HANDLE; vkCreateSampler(device, &c, nullptr, &x); made.push_back({s, x}); return x;
}
static bool lay_out(sky_pipeline *p, const sky_shader *const *shaders, int count) {
    std::vector<VkDescriptorSetLayoutBinding> b; std::vector<std::vector<VkSampler>> keep(2); int total = 0;
    for (int i = 0; i < count; i++) { VkShaderStageFlags stage = p->compute ? VK_SHADER_STAGE_COMPUTE_BIT : i ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT;
        for (int k = 0; k < shaders[i]->slot_count; k++) { auto &s = shaders[i]->slots[k]; p->slots.push_back({i, s});
            static const VkDescriptorType types[] = {VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE}; b.push_back({(uint32_t)s.binding, types[s.kind], 1, stage, nullptr}); }
        for (int k = 0; k < shaders[i]->sampler_count; k++) keep[i].push_back(sampler(shaders[i]->samplers[k])); total += shaders[i]->sampler_count; }
    VkDescriptorSetLayoutCreateInfo c{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO}; c.flags = VK_DESCRIPTOR_SET_LAYOUT_CREATE_PUSH_DESCRIPTOR_BIT_KHR; c.bindingCount = (uint32_t)b.size(); c.pBindings = b.data();
    if (vkCreateDescriptorSetLayout(device, &c, nullptr, &p->sets[0])) return false;
    for (int i = 0; i < 2; i++) { std::vector<VkDescriptorSetLayoutBinding> s; VkShaderStageFlags stage = p->compute ? VK_SHADER_STAGE_COMPUTE_BIT : i ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT;
        for (size_t k = 0; k < keep[i].size(); k++) s.push_back({(uint32_t)k, VK_DESCRIPTOR_TYPE_SAMPLER, 1, stage, &keep[i][k]});
        c.flags = 0; c.bindingCount = (uint32_t)s.size(); c.pBindings = s.data(); if (vkCreateDescriptorSetLayout(device, &c, nullptr, &p->sets[i + 1])) return false; }
    VkPipelineLayoutCreateInfo l{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO}; l.setLayoutCount = 3; l.pSetLayouts = p->sets; if (vkCreatePipelineLayout(device, &l, nullptr, &p->layout)) return false;
    VkDescriptorPoolSize z{VK_DESCRIPTOR_TYPE_SAMPLER, (uint32_t)std::max(total, 1)}; VkDescriptorPoolCreateInfo d{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO}; d.maxSets = 2; d.poolSizeCount = 1; d.pPoolSizes = &z;
    if (vkCreateDescriptorPool(device, &d, nullptr, &p->pool)) return false;
    VkDescriptorSetAllocateInfo a{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO}; a.descriptorPool = p->pool; a.descriptorSetCount = 2; a.pSetLayouts = p->sets + 1; return !vkAllocateDescriptorSets(device, &a, p->samplers);
}
static VkShaderModule module(const sky_shader &s) { VkShaderModuleCreateInfo c{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO}; c.codeSize = s.bytes; c.pCode = s.code; VkShaderModule m = VK_NULL_HANDLE; vkCreateShaderModule(device, &c, nullptr, &m); return m; }

sky_pipeline *sky_pipeline_draw(const sky_drawing *d, char *why, size_t room) {
    auto p = new sky_pipeline(); const sky_shader *both[] = {&d->vertex, &d->fragment};
    if (!lay_out(p, both, d->has_fragment ? 2 : 1)) { say(why, room, "No layout for %s.", d->vertex.name); sky_pipeline_free(p); return nullptr; }
    VkShaderModule m[2] = {module(d->vertex), d->has_fragment ? module(d->fragment) : VK_NULL_HANDLE};
    VkBool32 leafy = d->leafy; VkSpecializationMapEntry entry{0, 0, 4}; VkSpecializationInfo special{1, &entry, 4, &leafy};
    VkPipelineShaderStageCreateInfo st[2]{}; for (int i = 0; i < 2; i++) { st[i].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO; st[i].stage = i ? VK_SHADER_STAGE_FRAGMENT_BIT : VK_SHADER_STAGE_VERTEX_BIT; st[i].module = m[i]; st[i].pName = "main"; if (i && d->set_leafy) st[i].pSpecializationInfo = &special; }
    VkPipelineVertexInputStateCreateInfo vi{VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO}; VkPipelineInputAssemblyStateCreateInfo ia{VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO}; ia.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    VkPipelineViewportStateCreateInfo vp{VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO}; vp.viewportCount = vp.scissorCount = 1;
    VkPipelineRasterizationStateCreateInfo rs{VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO}; rs.lineWidth = 1;
    VkPipelineMultisampleStateCreateInfo ms{VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO}; ms.rasterizationSamples = (VkSampleCountFlagBits)d->samples; ms.alphaToCoverageEnable = d->set_leafy && d->leafy;
    VkPhysicalDeviceFeatures2 has{VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2}; vkGetPhysicalDeviceFeatures2(chip, &has); ms.alphaToOneEnable = ms.alphaToCoverageEnable && has.features.alphaToOne;
    VkPipelineDepthStencilStateCreateInfo ds{VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO};
    VkPipelineColorBlendAttachmentState at[4]{}; VkFormat formats[4]; for (int i = 0; i < d->color_count; i++) { formats[i] = form(d->colors[i]); at[i].colorWriteMask = 15; at[i].blendEnable = d->mix != SKY_COPY;
        bool light = d->mix == SKY_BRIGHTEN; at[i].srcColorBlendFactor = light ? VK_BLEND_FACTOR_DST_COLOR : VK_BLEND_FACTOR_ONE; at[i].srcAlphaBlendFactor = light ? VK_BLEND_FACTOR_ZERO : VK_BLEND_FACTOR_ONE;
        at[i].dstColorBlendFactor = at[i].dstAlphaBlendFactor = light ? VK_BLEND_FACTOR_ONE : VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA; }
    VkPipelineColorBlendStateCreateInfo cb{VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO}; cb.attachmentCount = (uint32_t)d->color_count; cb.pAttachments = at;
    VkDynamicState dyn[] = {VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR, VK_DYNAMIC_STATE_CULL_MODE, VK_DYNAMIC_STATE_FRONT_FACE, VK_DYNAMIC_STATE_PRIMITIVE_TOPOLOGY, VK_DYNAMIC_STATE_DEPTH_TEST_ENABLE, VK_DYNAMIC_STATE_DEPTH_WRITE_ENABLE, VK_DYNAMIC_STATE_DEPTH_COMPARE_OP};
    VkPipelineDynamicStateCreateInfo dy{VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO}; dy.dynamicStateCount = 8; dy.pDynamicStates = dyn;
    VkPipelineRenderingCreateInfo re{VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO}; re.colorAttachmentCount = (uint32_t)d->color_count; re.pColorAttachmentFormats = formats; re.depthAttachmentFormat = form(d->depth);
    VkGraphicsPipelineCreateInfo g{VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, &re}; g.stageCount = d->has_fragment ? 2 : 1; g.pStages = st; g.pVertexInputState = &vi; g.pInputAssemblyState = &ia; g.pViewportState = &vp; g.pRasterizationState = &rs; g.pMultisampleState = &ms;
    g.pDepthStencilState = &ds; g.pColorBlendState = &cb; g.pDynamicState = &dy; g.layout = p->layout;
    VkResult r = vkCreateGraphicsPipelines(device, cache, 1, &g, nullptr, &p->pipeline);
    if (!r && !d->has_fragment && clamps) { rs.depthClampEnable = VK_TRUE; r = vkCreateGraphicsPipelines(device, cache, 1, &g, nullptr, &p->clamped); } // only shadow maps hold on to what lies outside
    for (auto x : m) if (x) vkDestroyShaderModule(device, x, nullptr);
    if (r) { say(why, room, "The graphics driver refused %s (%d).", d->vertex.name, r); sky_pipeline_free(p); return nullptr; }
    return p;
}
sky_pipeline *sky_pipeline_compute(const sky_shader *s, char *why, size_t room) {
    auto p = new sky_pipeline(); p->compute = true; if (!lay_out(p, &s, 1)) { say(why, room, "No layout for %s.", s->name); sky_pipeline_free(p); return nullptr; }
    VkComputePipelineCreateInfo c{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO}; c.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO; c.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT; c.stage.module = module(*s); c.stage.pName = "main"; c.layout = p->layout;
    VkResult r = vkCreateComputePipelines(device, cache, 1, &c, nullptr, &p->pipeline); vkDestroyShaderModule(device, c.stage.module, nullptr);
    if (r) { say(why, room, "The graphics driver refused %s (%d).", s->name, r); sky_pipeline_free(p); return nullptr; }
    return p;
}
void sky_pipeline_free(sky_pipeline *p) {
    if (!p) return;
    for (auto x : {p->pipeline, p->clamped}) if (x) vkDestroyPipeline(device, x, nullptr);
    if (p->layout) vkDestroyPipelineLayout(device, p->layout, nullptr); if (p->pool) vkDestroyDescriptorPool(device, p->pool, nullptr); for (auto s : p->sets) if (s) vkDestroyDescriptorSetLayout(device, s, nullptr); delete p;
}

// ---- lists of commands ----------------------------------------------------------------
sky_list *sky_list_begin(void) {
    sky_list *l = nullptr; { std::lock_guard<std::mutex> hold(spare_lock); if (!spare.empty()) { l = spare.back(); spare.pop_back(); } }
    if (!l) {
        l = new sky_list(); VkCommandPoolCreateInfo p{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO}; p.flags = VK_COMMAND_POOL_CREATE_TRANSIENT_BIT; p.queueFamilyIndex = family;
        VkFenceCreateInfo f{VK_STRUCTURE_TYPE_FENCE_CREATE_INFO}; VkQueryPoolCreateInfo q{VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO}; q.queryType = VK_QUERY_TYPE_TIMESTAMP; q.queryCount = 2;
        if (vkCreateCommandPool(device, &p, nullptr, &l->pool) || vkCreateFence(device, &f, nullptr, &l->fence) || vkCreateQueryPool(device, &q, nullptr, &l->clock)) { delete l; return nullptr; }
        VkCommandBuffer two[2]; VkCommandBufferAllocateInfo a{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO}; a.commandPool = l->pool; a.commandBufferCount = 2; if (vkAllocateCommandBuffers(device, &a, two)) { delete l; return nullptr; } l->head = two[0]; l->body = two[1];
    }
    l->sent = false; l->fresh(); VkCommandBufferBeginInfo b{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO}; b.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT; vkBeginCommandBuffer(l->body, &b); return l;
}
// ---- the window -----------------------------------------------------------------------
namespace {
bool rebuild(int w, int h) {
    std::lock_guard<std::mutex> one(queue_lock); vkDeviceWaitIdle(device);
    VkSurfaceCapabilitiesKHR can; if (vkGetPhysicalDeviceSurfaceCapabilitiesKHR(chip, surface, &can)) return false;
    VkExtent2D size = can.currentExtent;
    if (size.width == 0xffffffff) size = {std::clamp((uint32_t)w, can.minImageExtent.width, can.maxImageExtent.width), std::clamp((uint32_t)h, can.minImageExtent.height, can.maxImageExtent.height)};
    if (!size.width || !size.height || !(can.supportedUsageFlags & VK_IMAGE_USAGE_TRANSFER_DST_BIT)) return false;
    uint32_t n = 0; vkGetPhysicalDeviceSurfaceFormatsKHR(chip, surface, &n, nullptr); std::vector<VkSurfaceFormatKHR> all(n); vkGetPhysicalDeviceSurfaceFormatsKHR(chip, surface, &n, all.data()); if (all.empty()) return false;
    VkSurfaceFormatKHR pick = all[0]; for (auto &f : all) if (f.format == VK_FORMAT_B8G8R8A8_UNORM && f.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR) pick = f;
    VkSwapchainCreateInfoKHR c{VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR}; c.surface = surface; c.minImageCount = can.maxImageCount ? std::min(can.minImageCount + 1, can.maxImageCount) : can.minImageCount + 1;
    c.imageFormat = pick.format; c.imageColorSpace = pick.colorSpace; c.imageExtent = size; c.imageArrayLayers = 1; c.imageUsage = VK_IMAGE_USAGE_TRANSFER_DST_BIT; c.preTransform = can.currentTransform;
    c.compositeAlpha = (can.supportedCompositeAlpha & VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR) ? VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR : VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR;
    c.presentMode = VK_PRESENT_MODE_FIFO_KHR; c.clipped = VK_TRUE; c.oldSwapchain = screen.chain; // in step with the screen, which every driver offers
    VkSwapchainKHR next; if (vkCreateSwapchainKHR(device, &c, nullptr, &next)) return false;
    if (screen.chain) vkDestroySwapchainKHR(device, screen.chain, nullptr);
    screen.chain = next; screen.size = size; screen.asked_w = w; screen.asked_h = h; screen.stale = false;
    uint32_t m = 0; vkGetSwapchainImagesKHR(device, next, &m, nullptr); screen.images.resize(m); vkGetSwapchainImagesKHR(device, next, &m, screen.images.data());
    VkSemaphoreCreateInfo s{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO}; while (screen.done.size() < m) { VkSemaphore x; if (vkCreateSemaphore(device, &s, nullptr, &x)) return false; screen.done.push_back(x); }
    return true;
}
void move(VkCommandBuffer c, VkImage image, VkImageLayout from, VkImageLayout to, VkPipelineStageFlags2 s0, VkAccessFlags2 a0, VkPipelineStageFlags2 s1, VkAccessFlags2 a1) {
    VkImageMemoryBarrier2 b{VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2}; b.srcStageMask = s0; b.srcAccessMask = a0; b.dstStageMask = s1; b.dstAccessMask = a1; b.oldLayout = from; b.newLayout = to;
    b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED; b.image = image; b.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    VkDependencyInfo d{VK_STRUCTURE_TYPE_DEPENDENCY_INFO}; d.imageMemoryBarrierCount = 1; d.pImageMemoryBarriers = &b; vkCmdPipelineBarrier2(c, &d);
}
} // namespace

void sky_present(sky_list *l, sky_texture *from, int width, int height) {
    if (!surface || l->shown >= 0) return;
    if (!l->got) { VkSemaphoreCreateInfo s{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO}; if (vkCreateSemaphore(device, &s, nullptr, &l->got)) return; }
    uint32_t i = 0; VkResult r = VK_ERROR_OUT_OF_DATE_KHR;
    for (int again = 0; again < 2 && r == VK_ERROR_OUT_OF_DATE_KHR; again++) {
        if ((screen.stale || width != screen.asked_w || height != screen.asked_h) && !rebuild(width, height)) return;
        r = vkAcquireNextImageKHR(device, screen.chain, UINT64_MAX, l->got, VK_NULL_HANDLE, &i);
        if (r == VK_ERROR_OUT_OF_DATE_KHR) screen.stale = true;
    }
    if (r != VK_SUCCESS && r != VK_SUBOPTIMAL_KHR) return;
    const VkPipelineStageFlags2 T = VK_PIPELINE_STAGE_2_TRANSFER_BIT, ALL = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
    move(l->body, from->image, REST, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, ALL, VK_ACCESS_2_MEMORY_WRITE_BIT, T, VK_ACCESS_2_TRANSFER_READ_BIT);
    move(l->body, screen.images[i], UNKNOWN, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, T, 0, T, VK_ACCESS_2_TRANSFER_WRITE_BIT);
    VkImageBlit b{}; b.srcSubresource = b.dstSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1}; b.srcOffsets[1] = {from->width, from->height, 1}; b.dstOffsets[1] = {(int)screen.size.width, (int)screen.size.height, 1};
    vkCmdBlitImage(l->body, from->image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, screen.images[i], VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &b, VK_FILTER_LINEAR);
    move(l->body, screen.images[i], VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, T, VK_ACCESS_2_TRANSFER_WRITE_BIT, ALL, 0);
    move(l->body, from->image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, REST, T, 0, ALL, VK_ACCESS_2_MEMORY_READ_BIT | VK_ACCESS_2_MEMORY_WRITE_BIT);
    l->shown = (int)i;
}

bool sky_list_commit(sky_list *l) {
    VkMemoryBarrier2 m{VK_STRUCTURE_TYPE_MEMORY_BARRIER_2}; m.srcStageMask = VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_2_TRANSFER_BIT; m.srcAccessMask = VK_ACCESS_2_SHADER_WRITE_BIT | VK_ACCESS_2_TRANSFER_WRITE_BIT; m.dstStageMask = VK_PIPELINE_STAGE_2_HOST_BIT; m.dstAccessMask = VK_ACCESS_2_HOST_READ_BIT;
    VkDependencyInfo d{VK_STRUCTURE_TYPE_DEPENDENCY_INFO}; d.memoryBarrierCount = 1; d.pMemoryBarriers = &m; vkCmdPipelineBarrier2(l->body, &d); vkCmdWriteTimestamp2(l->body, VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, l->clock, 1); if (vkEndCommandBuffer(l->body)) return false;
    std::lock_guard<std::mutex> one(queue_lock); // what waits must reach the chip in the same order as the lists that use it
    std::vector<Waiting> w; { std::lock_guard<std::mutex> hold(waiting_lock); w.swap(waiting); }
    VkCommandBufferBeginInfo b{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO}; b.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT; vkBeginCommandBuffer(l->head, &b); vkCmdResetQueryPool(l->head, l->clock, 0, 2); vkCmdWriteTimestamp2(l->head, VK_PIPELINE_STAGE_2_TOP_OF_PIPE_BIT, l->clock, 0);
    Barriers before, after; std::map<sky_texture *, bool> seen; // whether it is new
    l->number = ++lists; flying[l->number]; for (auto &x : w) { x.to->carrier = l->number; auto i = seen.find(x.to); if (i == seen.end()) seen[x.to] = !x.from; }
    const VkPipelineStageFlags2 T = VK_PIPELINE_STAGE_2_TRANSFER_BIT; for (auto &s : seen) { before.add(s.first, s.second ? UNKNOWN : REST, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, READERS, 0, T, VK_ACCESS_2_TRANSFER_WRITE_BIT); after.add(s.first, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, REST, T, VK_ACCESS_2_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, VK_ACCESS_2_MEMORY_READ_BIT | VK_ACCESS_2_MEMORY_WRITE_BIT); }
    before.go(l->head); for (auto &x : w) if (x.from) { vkCmdCopyBufferToImage(l->head, x.from->buffer, x.to->image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &x.where); l->staging.push_back(x.from); } after.go(l->head); vkEndCommandBuffer(l->head);
    VkCommandBufferSubmitInfo c[2]{}; c[0].sType = c[1].sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO; c[0].commandBuffer = l->head; c[1].commandBuffer = l->body;
    VkSubmitInfo2 s{VK_STRUCTURE_TYPE_SUBMIT_INFO_2}; s.commandBufferInfoCount = 2; s.pCommandBufferInfos = c;
    VkSemaphoreSubmitInfo wait{VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO}, signal{VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO};
    if (l->shown >= 0) { wait.semaphore = l->got; wait.stageMask = VK_PIPELINE_STAGE_2_TRANSFER_BIT; signal.semaphore = screen.done[l->shown]; signal.stageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT; s.waitSemaphoreInfoCount = s.signalSemaphoreInfoCount = 1; s.pWaitSemaphoreInfos = &wait; s.pSignalSemaphoreInfos = &signal; }
    l->sent = !vkQueueSubmit2(queue, 1, &s, l->fence);
    if (l->sent && l->shown >= 0) {
        uint32_t i = (uint32_t)l->shown; VkPresentInfoKHR p{VK_STRUCTURE_TYPE_PRESENT_INFO_KHR}; p.waitSemaphoreCount = 1; p.pWaitSemaphores = &screen.done[i]; p.swapchainCount = 1; p.pSwapchains = &screen.chain; p.pImageIndices = &i;
        VkResult r = vkQueuePresentKHR(queue, &p); if (r == VK_ERROR_OUT_OF_DATE_KHR || r == VK_SUBOPTIMAL_KHR) screen.stale = true;
    }
    l->shown = -1; return l->sent;
}
bool sky_list_wait(sky_list *l, double *seconds) {
    if (seconds) *seconds = 0; if (!l->sent) return false;
    if (vkWaitForFences(device, 1, &l->fence, VK_TRUE, UINT64_MAX)) return false;
    uint64_t t[2] = {}; if (seconds && !vkGetQueryPoolResults(device, l->clock, 0, 2, sizeof t, t, 8, VK_QUERY_RESULT_64_BIT)) *seconds = double(t[1] - t[0]) * about.properties.limits.timestampPeriod * 1e-9;
    return true;
}
void sky_list_free(sky_list *l) {
    if (l->sent) { vkWaitForFences(device, 1, &l->fence, VK_TRUE, UINT64_MAX); vkResetFences(device, 1, &l->fence); } else vkEndCommandBuffer(l->body);
    if (l->number) { std::lock_guard<std::mutex> one(queue_lock); auto f = flying.find(l->number); if (f != flying.end()) { for (auto t : f->second) gone(t); flying.erase(f); } l->number = 0; }
    for (auto b : l->staging) sky_buffer_free(b); l->staging.clear(); vkResetCommandPool(device, l->pool, 0);
    std::lock_guard<std::mutex> hold(spare_lock); for (auto &c : l->bytes) { c.used = 0; chunks.push_back(c); } l->bytes.clear(); spare.push_back(l);
}

// ---- drawing --------------------------------------------------------------------------
void sky_pass_begin(sky_list *l, const sky_target *colors, int count, const sky_target *depth) {
    l->colors.assign(colors, colors + count); l->has_depth = depth; if (depth) l->depth = *depth; l->fresh(); Barriers b; VkRenderingAttachmentInfo a[4]{}, z{VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO}; sky_texture *any = count ? colors[0].to : depth->to;
    const VkAccessFlags2 CW = VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT | VK_ACCESS_2_COLOR_ATTACHMENT_READ_BIT, DW = VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT | VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT;
    auto enter = [&](const sky_target &t, bool dark) { VkImageLayout in = dark ? VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL : VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL; VkPipelineStageFlags2 s = dark ? DEPTHS : COLORS; VkAccessFlags2 w = dark ? DW : CW;
        b.add(t.to, t.load == SKY_KEEP ? REST : UNKNOWN, in, READERS | s, t.to->passing ? w : 0, s, w, 0, 1); if (t.resolved) b.add(t.resolved, UNKNOWN, in, READERS, 0, COLORS | s, CW | w, 0, 1); };
    auto fill = [&](const sky_target &t, bool dark, VkRenderingAttachmentInfo &i) { i.sType = VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO; i.imageView = t.to->draw ? t.to->draw : t.to->view; i.imageLayout = dark ? VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL : VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
        i.loadOp = t.load == SKY_KEEP ? VK_ATTACHMENT_LOAD_OP_LOAD : t.load == SKY_CLEAR ? VK_ATTACHMENT_LOAD_OP_CLEAR : VK_ATTACHMENT_LOAD_OP_DONT_CARE; i.storeOp = t.store ? VK_ATTACHMENT_STORE_OP_STORE : VK_ATTACHMENT_STORE_OP_DONT_CARE;
        if (dark) i.clearValue.depthStencil = {t.clear[0], 0}; else memcpy(i.clearValue.color.float32, t.clear, 16);
        if (t.resolved) { i.resolveMode = dark ? VK_RESOLVE_MODE_SAMPLE_ZERO_BIT : VK_RESOLVE_MODE_AVERAGE_BIT; i.resolveImageView = t.resolved->draw ? t.resolved->draw : t.resolved->view; i.resolveImageLayout = i.imageLayout; } };
    for (int i = 0; i < count; i++) { enter(colors[i], false); fill(colors[i], false, a[i]); } if (depth) { enter(*depth, true); fill(*depth, true, z); }
    b.go(l->body); VkRenderingInfo r{VK_STRUCTURE_TYPE_RENDERING_INFO}; r.renderArea.extent = {(uint32_t)any->width, (uint32_t)any->height}; r.layerCount = 1; r.colorAttachmentCount = (uint32_t)count; r.pColorAttachments = a; r.pDepthAttachment = depth ? &z : nullptr; vkCmdBeginRendering(l->body, &r);
    VkViewport v{0, (float)any->height, (float)any->width, -(float)any->height, 0, 1}; vkCmdSetViewport(l->body, 0, 1, &v); vkCmdSetScissor(l->body, 0, 1, &r.renderArea); // up is up, as in Metal
    sky_cull(l, false, false); sky_depth(l, 0, false);
}
void sky_pass_end(sky_list *l) {
    vkCmdEndRendering(l->body); Barriers b; const VkPipelineStageFlags2 next = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT; const VkAccessFlags2 see = VK_ACCESS_2_MEMORY_READ_BIT | VK_ACCESS_2_MEMORY_WRITE_BIT;
    auto leave = [&](const sky_target &t, bool dark) { VkImageLayout in = dark ? VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL : VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL; VkAccessFlags2 w = VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT | (dark ? VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT : 0);
        for (auto x : {t.to, t.resolved}) if (x && !x->passing) b.add(x, in, REST, COLORS | (dark ? DEPTHS : 0), w, next, see, 0, 1); };
    for (auto &c : l->colors) leave(c, false); if (l->has_depth) leave(l->depth, true); b.go(l->body);
}
void sky_compute_begin(sky_list *l) { l->fresh(); l->written.clear(); }
void sky_compute_end(sky_list *l) {
    Barriers b; for (auto t : l->written) b.add(t, VK_IMAGE_LAYOUT_GENERAL, REST, VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT, VK_ACCESS_2_SHADER_WRITE_BIT, VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, VK_ACCESS_2_MEMORY_READ_BIT | VK_ACCESS_2_MEMORY_WRITE_BIT, 0, 1); b.go(l->body); l->written.clear();
    VkMemoryBarrier2 m{VK_STRUCTURE_TYPE_MEMORY_BARRIER_2}; m.srcStageMask = VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT; m.srcAccessMask = VK_ACCESS_2_SHADER_WRITE_BIT; m.dstStageMask = READERS; m.dstAccessMask = VK_ACCESS_2_SHADER_READ_BIT; VkDependencyInfo d{VK_STRUCTURE_TYPE_DEPENDENCY_INFO}; d.memoryBarrierCount = 1; d.pMemoryBarriers = &m; vkCmdPipelineBarrier2(l->body, &d);
}
void sky_use(sky_list *l, sky_pipeline *p) { l->now = p; }
void sky_depth(sky_list *l, int compare, bool write) { static const VkCompareOp all[] = {VK_COMPARE_OP_ALWAYS, VK_COMPARE_OP_LESS, VK_COMPARE_OP_GREATER, VK_COMPARE_OP_GREATER_OR_EQUAL}; vkCmdSetDepthTestEnable(l->body, compare || write); vkCmdSetDepthWriteEnable(l->body, write); vkCmdSetDepthCompareOp(l->body, all[compare]); }
void sky_cull(sky_list *l, bool back, bool counter) { vkCmdSetCullMode(l->body, back ? VK_CULL_MODE_BACK_BIT : VK_CULL_MODE_NONE); vkCmdSetFrontFace(l->body, counter ? VK_FRONT_FACE_COUNTER_CLOCKWISE : VK_FRONT_FACE_CLOCKWISE); }
void sky_clamp(sky_list *l, bool on) { l->clamp = on; }
void sky_set_bytes(sky_list *l, int stage, int slot, const void *from, size_t n) {
    size_t line = std::max<size_t>({(size_t)about.properties.limits.minUniformBufferOffsetAlignment, (size_t)about.properties.limits.minStorageBufferOffsetAlignment, 16}), room = (n + line - 1) / line * line; if (room > CHUNK) return;
    if (l->bytes.empty() || l->bytes.back().used + room > CHUNK) { Chunk c{nullptr, 0}; { std::lock_guard<std::mutex> hold(spare_lock); if (!chunks.empty()) { c = chunks.back(); chunks.pop_back(); } } if (!c.buffer) c.buffer = sky_buffer_make(CHUNK); if (!c.buffer) return; l->bytes.push_back(c); }
    Chunk &c = l->bytes.back(); memcpy((char *)sky_buffer_memory(c.buffer) + c.used, from, n); auto &b = l->state[stage][0][slot]; b.buffer = {c.buffer->buffer, c.used, n}; b.changed = true; c.used += room;
}
void sky_set_buffer(sky_list *l, int stage, int slot, sky_buffer *x, size_t offset) { auto &b = l->state[stage][0][slot]; b.buffer = {x->buffer, offset, x->length - std::min(offset, x->length)}; b.changed = true; }
void sky_set_texture(sky_list *l, int stage, int slot, sky_texture *t) { auto &b = l->state[stage][1][slot]; if (b.texture != t) { b.texture = t; b.changed = true; } }

static bool ready(sky_list *l) { // brings the chip up to date with what was set since the last drawing
    sky_pipeline *p = l->now; if (!p) return false; auto point = p->compute ? VK_PIPELINE_BIND_POINT_COMPUTE : VK_PIPELINE_BIND_POINT_GRAPHICS; bool all = p != l->bound;
    if (all || l->clamp != l->clamp_bound) { vkCmdBindPipeline(l->body, point, l->clamp && p->clamped ? p->clamped : p->pipeline); l->clamp_bound = l->clamp; }
    if (all) { vkCmdBindDescriptorSets(l->body, point, p->layout, 1, 2, p->samplers, 0, nullptr); l->bound = p; }
    VkWriteDescriptorSet w[40]; VkDescriptorImageInfo pics[40]; int n = 0; Barriers b;
    for (auto &[stage, s] : p->slots) {
        bool picture = s.kind >= 2; auto &x = l->state[stage][picture][s.slot]; if (!all && !x.changed) continue; if (n == 40) break;
        VkWriteDescriptorSet &d = w[n] = {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET}; d.dstBinding = (uint32_t)s.binding; d.descriptorCount = 1;
        if (!picture) { if (!x.buffer.buffer) x.buffer = {nothing->buffer, 0, 65536}; if (s.kind == 0) x.buffer.range = std::min<VkDeviceSize>(x.buffer.range, about.properties.limits.maxUniformBufferRange); d.descriptorType = s.kind ? VK_DESCRIPTOR_TYPE_STORAGE_BUFFER : VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER; d.pBufferInfo = &x.buffer; }
        else { sky_texture *t = x.texture && x.texture->solid == s.solid ? x.texture : s.solid ? none3D : none2D; bool write = s.kind == 3; pics[n] = {VK_NULL_HANDLE, write && t->draw ? t->draw : t->view, write ? VK_IMAGE_LAYOUT_GENERAL : REST};
            if (write && std::find(l->written.begin(), l->written.end(), t) == l->written.end()) { b.add(t, UNKNOWN, VK_IMAGE_LAYOUT_GENERAL, READERS, 0, VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT, VK_ACCESS_2_SHADER_WRITE_BIT, 0, 1); l->written.push_back(t); }
            d.descriptorType = write ? VK_DESCRIPTOR_TYPE_STORAGE_IMAGE : VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE; d.pImageInfo = &pics[n]; }
        n++;
    }
    b.go(l->body); if (n) vkCmdPushDescriptorSetKHR(l->body, point, p->layout, 0, (uint32_t)n, w);
    for (auto &[stage, s] : p->slots) l->state[stage][s.kind >= 2][s.slot].changed = false; // others keep their mark until a pipeline that uses them comes
    return true;
}
static void shape(sky_list *l, bool strip) { if (!l->topology_known || l->strip_bound != strip) { vkCmdSetPrimitiveTopology(l->body, strip ? VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP : VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST); l->topology_known = true; l->strip_bound = strip; } }
void sky_draw(sky_list *l, bool strip, int first, int count, int copies) { if (!ready(l)) return; shape(l, strip); vkCmdDraw(l->body, (uint32_t)count, (uint32_t)copies, (uint32_t)first, 0); }
void sky_draw_indexed(sky_list *l, sky_buffer *b, size_t offset, bool wide, int count, int copies) { if (!ready(l)) return; shape(l, false); vkCmdBindIndexBuffer(l->body, b->buffer, offset, wide ? VK_INDEX_TYPE_UINT32 : VK_INDEX_TYPE_UINT16); vkCmdDrawIndexed(l->body, (uint32_t)count, (uint32_t)copies, 0, 0, 0); }
void sky_dispatch(sky_list *l, int x, int y, int z) { if (ready(l)) vkCmdDispatch(l->body, (uint32_t)x, (uint32_t)y, (uint32_t)z); }

// ---- copying ----------------------------------------------------------------------------
void sky_sizes(sky_list *l, sky_texture *t) { // each size from the one above it
    const VkPipelineStageFlags2 T = VK_PIPELINE_STAGE_2_TRANSFER_BIT, A = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT; const VkAccessFlags2 R = VK_ACCESS_2_TRANSFER_READ_BIT, W = VK_ACCESS_2_TRANSFER_WRITE_BIT, M = VK_ACCESS_2_MEMORY_READ_BIT | VK_ACCESS_2_MEMORY_WRITE_BIT; const VkImageLayout S = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, D = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    if (t->sizes < 2) return; Barriers b; b.add(t, REST, S, A, M, T, R, 0, 1); b.add(t, UNKNOWN, D, READERS, 0, T, W, 1, t->sizes - 1); b.go(l->body);
    for (int i = 1; i < t->sizes; i++) { auto s = [t](int n, int i) { return std::max(n >> i, 1); }; VkImageBlit x{}; x.srcSubresource = {part(t), (uint32_t)i - 1, 0, 1}; x.dstSubresource = {part(t), (uint32_t)i, 0, 1};
        x.srcOffsets[1] = {s(t->width, i - 1), s(t->height, i - 1), s(t->depth, i - 1)}; x.dstOffsets[1] = {s(t->width, i), s(t->height, i), s(t->depth, i)}; vkCmdBlitImage(l->body, t->image, S, t->image, D, 1, &x, VK_FILTER_LINEAR);
        b.add(t, D, S, T, W, T, R, i, 1); b.go(l->body); }
    b.add(t, S, REST, T, R, A, M); b.go(l->body);
}
void sky_copy(sky_list *l, sky_texture *f, int size, int x, int y, int w, int h, sky_texture *t, int to, int tx, int ty) {
    const VkPipelineStageFlags2 T = VK_PIPELINE_STAGE_2_TRANSFER_BIT, A = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT; const VkAccessFlags2 R = VK_ACCESS_2_TRANSFER_READ_BIT, W = VK_ACCESS_2_TRANSFER_WRITE_BIT, M = VK_ACCESS_2_MEMORY_READ_BIT | VK_ACCESS_2_MEMORY_WRITE_BIT; const VkImageLayout S = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, D = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    Barriers b; b.add(f, REST, S, A, M, T, R, size, 1); b.add(t, REST, D, A, M, T, W, to, 1); b.go(l->body); VkImageCopy c{}; c.srcSubresource = {part(f), (uint32_t)size, 0, 1}; c.dstSubresource = {part(t), (uint32_t)to, 0, 1}; c.srcOffset = {x, y, 0}; c.dstOffset = {tx, ty, 0}; c.extent = {(uint32_t)w, (uint32_t)h, 1};
    vkCmdCopyImage(l->body, f->image, S, t->image, D, 1, &c); b.add(f, S, REST, T, R, A, M, size, 1); b.add(t, D, REST, T, W, A, M, to, 1); b.go(l->body);
}
void sky_copy_out(sky_list *l, sky_texture *f, int size, int w, int h, sky_buffer *to, size_t offset, size_t row) {
    const VkPipelineStageFlags2 T = VK_PIPELINE_STAGE_2_TRANSFER_BIT, A = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT; const VkAccessFlags2 R = VK_ACCESS_2_TRANSFER_READ_BIT, M = VK_ACCESS_2_MEMORY_READ_BIT | VK_ACCESS_2_MEMORY_WRITE_BIT; const VkImageLayout S = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    Barriers b; b.add(f, REST, S, A, M, T, R, size, 1); b.go(l->body); VkBufferImageCopy c{}; c.bufferOffset = offset; c.bufferRowLength = (uint32_t)(row / block_bytes(f->format) * block_side(f->format)); c.imageSubresource = {part(f), (uint32_t)size, 0, 1}; c.imageExtent = {(uint32_t)w, (uint32_t)h, 1};
    vkCmdCopyImageToBuffer(l->body, f->image, S, to->buffer, 1, &c); b.add(f, S, REST, T, R, A, M, size, 1); b.go(l->body);
}
