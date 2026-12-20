#include<stdio.h>
#include<stdlib.h>
#include<unistd.h>
#include<sys/types.h>     
#include<sys/stat.h>       
#include<fcntl.h>   
#include<termios.h> 
#include<errno.h>
#include<string.h>    
#include<unistd.h>      
#include<pthread.h> 

#include<stdint.h> 

#include <linux/input.h>
#include "ukey.h"

#define TRIMUI_TMP       "/dev"  //"/tmp"
#define TRIMUI_DATA      "/sdcard/Documents" //"/mnt/UDISK"

//====================== joypad cal ========================= 
#define DEBUG_AXIS                   (0)
#define TRIMUI_AXIS_RANGE            (32760)
#define TRIMUI_AXIS_MAX              (32760)
#define TRIMUI_AXIS_MIN              (-32760)
#define TRIMUI_AXIS_MAX_TRIGGER      (0x3FF)
#define TRIMUI_AXIS_MIN_TRIGGER      (0)
// #define TRIMUI_AXIS_SCALE(x)         (x * 300 / 256)
#define TRIMUI_AXIS_SCALE(x)         (x)   //no sensitivity scale
#define TRIMUI_AXIS_SCALE_TRIGGER(x) (x)   //no sensitivity scale

struct PK_CAL
{
    int x_min;
    int x_max;
    int y_min;
    int y_max;
    int x_zero;
    int y_zero; 
    int z_min;
    int z_max;
    float deadzone;
};

#if 0
#define PK_ADC_DEFAULT_MAX_X   (2900)
#define PK_ADC_DEFAULT_ZERO_X  (1980)
#define PK_ADC_DEFAULT_MIN_X   (935)

#define PK_ADC_DEFAULT_MAX_Y   (3200)
#define PK_ADC_DEFAULT_ZERO_Y  (2090)
#define PK_ADC_DEFAULT_MIN_Y   (900)
#else
//20231107 for new joystick
#define PK_ADC_DEFAULT_MAX_X   (2850)
#define PK_ADC_DEFAULT_ZERO_X  (2048)
#define PK_ADC_DEFAULT_MIN_X   (1150)

#define PK_ADC_DEFAULT_MAX_Y   (2850)
#define PK_ADC_DEFAULT_ZERO_Y  (2048)
#define PK_ADC_DEFAULT_MIN_Y   (1150)

#define PK_ADC_DEFAULT_MAX_Z   (750)
#define PK_ADC_DEFAULT_MIN_Z   (250)

#define PK_ADC_DEFAULT_DEADZONE   (0.1)
#endif

//static int PK_ADC_DEAD_ZONE       =  (TRIMUI_AXIS_RANGE >> 3);
static int PK_ADC_DEAD_ZONE_SQUA  =  (TRIMUI_AXIS_RANGE >> 3) * (TRIMUI_AXIS_RANGE >> 3);
static int PK_REPORT_THRESHOLD    = (TRIMUI_AXIS_RANGE >> 8);
#ifdef TRIMUI_ENABLE_ANALOG_TRIGGER
static int PK_REPORT_THRESHOLD_TRIGGER    = (2);
#endif

// /sdcard/Documents/joypad.config 
#define JOYPAD_CONFIG_FILE_LEFT     TRIMUI_DATA"/joypad.config"
#define JOYPAD_CONFIG_FILE_RIGHT    TRIMUI_DATA"/joypad_right.config"

static struct PK_CAL s_cal_l;
static struct PK_CAL s_cal_r;

static int getKeyValueDefault(const char * str, const char * key, int defaultValue)
{
	int index;
	char buf[16];
	const char * p = strstr(str, key);
	if (!p) 
		return defaultValue;

	p = strchr(p, '=');
	if (!p) 
		return defaultValue;

	memset(buf, 0, sizeof(buf));
	memcpy(buf, p + 1, 4);

	index = defaultValue;
	sscanf(buf, "%d", &index);
	return index;
}

static float getKeyValueDefaultFloat(const char * str, const char * key, float defaultValue)
{
	float index;
	const char * p = strstr(str, key);
	if (!p)
		return defaultValue;

	p = strchr(p, '=');
	if (!p)
		return defaultValue;

	index = defaultValue;
	sscanf(p+1, "%f", &index);
	return index;
}


int fileToMem(const char * path, void * data)
{
	int len, fileLen;
	FILE * fp = fopen(path, "r");
	if (!fp) {
		//printf("can not open %s\n", path);
		return 0;
	}
	fseek(fp, 0, SEEK_END);
	fileLen = ftell(fp);
	//printf("file %s len=%d\n", path, fileLen);
	fseek(fp, 0, SEEK_SET);
	len = fread(data, 1, fileLen, fp);
	fclose(fp);
	return len;
}

static void defaule_cal_config(struct PK_CAL * cal)
{
    tprintf("defaule_cal_config\n");
    if(!cal)
        return;
    cal->x_min = PK_ADC_DEFAULT_MIN_X;
	cal->x_max = PK_ADC_DEFAULT_MAX_X;
	cal->y_min = PK_ADC_DEFAULT_MIN_Y;
	cal->y_max = PK_ADC_DEFAULT_MAX_Y;
	cal->x_zero = PK_ADC_DEFAULT_ZERO_X;
	cal->y_zero = PK_ADC_DEFAULT_ZERO_Y;
	cal->z_min = PK_ADC_DEFAULT_MIN_Z;
	cal->z_max = PK_ADC_DEFAULT_MAX_Z;
    cal->deadzone = PK_ADC_DEFAULT_DEADZONE;
}

static struct PK_CAL pk_read_cal_config(const char * configFile)
{
    struct PK_CAL cal;
	char configBuf[4096];
	memset(configBuf, 0, sizeof(configBuf));
	fileToMem(configFile, configBuf);

    // x_min=83
    // x_max=195
    // y_min=74
    // y_max=226
    // x_zero=134
    // y_zero=148

    cal.x_min = getKeyValueDefault(configBuf, "x_min", PK_ADC_DEFAULT_MIN_X);
	cal.x_max = getKeyValueDefault(configBuf, "x_max", PK_ADC_DEFAULT_MAX_X);
	cal.y_min = getKeyValueDefault(configBuf, "y_min", PK_ADC_DEFAULT_MIN_Y);
	cal.y_max = getKeyValueDefault(configBuf, "y_max", PK_ADC_DEFAULT_MAX_Y);
	cal.x_zero = getKeyValueDefault(configBuf, "x_zero", PK_ADC_DEFAULT_ZERO_X);
	cal.y_zero = getKeyValueDefault(configBuf, "y_zero", PK_ADC_DEFAULT_ZERO_Y);
	cal.z_min = getKeyValueDefault(configBuf, "z_min", PK_ADC_DEFAULT_MIN_Z);
	cal.z_max = getKeyValueDefault(configBuf, "z_max", PK_ADC_DEFAULT_MAX_Z);
    cal.deadzone = getKeyValueDefaultFloat(configBuf, "deadzone", PK_ADC_DEFAULT_DEADZONE);

    if(cal.x_max == cal.x_zero || cal.x_min == cal.x_zero)
        defaule_cal_config(&cal);
    if(cal.y_max == cal.y_zero || cal.y_min == cal.y_zero)
        defaule_cal_config(&cal);

    tprintf("pk_read_cal_config: [%d %d %d] [%d %d %d] z-trigger[%d %d] deadzone[%.2f]\n", 
        cal.x_min,
        cal.x_zero,
        cal.x_max,
        cal.y_min,
        cal.y_zero,
        cal.y_max,
        cal.z_min,
        cal.z_max,
        cal.deadzone        
    );

    //update deadzone
    float dead_radius = cal.deadzone * TRIMUI_AXIS_RANGE;
    PK_ADC_DEAD_ZONE_SQUA = (int)(dead_radius * dead_radius);
    tprintf("pk dead zone radius:%f\n", dead_radius);
    return cal;
}

int pk_frame_to_axis_x(struct PK_CAL * cal, int rawX)
{
    if(!cal)
        return rawX;

    // if(rawX > 0 && rawX < PK_ADC_DEAD_ZONE)
    //     return 0;

    // if(rawX < 0 && rawX > -(PK_ADC_DEAD_ZONE))
    //     return 0;

    int value = 0;
    if(rawX > cal->x_zero)
    {
        value = (rawX - cal->x_zero) * TRIMUI_AXIS_RANGE / (cal->x_max - cal->x_zero);
        value = TRIMUI_AXIS_SCALE(value);
        if(value > TRIMUI_AXIS_RANGE)
            value = TRIMUI_AXIS_RANGE;
    }

    if(rawX < cal->x_zero)
    {
        value =  (rawX - cal->x_zero) * TRIMUI_AXIS_RANGE / (cal->x_zero - cal->x_min);
        value = TRIMUI_AXIS_SCALE(value);
        if(value < -TRIMUI_AXIS_RANGE)
            value = -TRIMUI_AXIS_RANGE;
    }
#if 1 
    return value;  //2026707
#else
    return -value;  //20231025 for flip X
#endif
}

int pk_frame_to_axis_y(struct PK_CAL * cal, int rawY)
{
    if(!cal)
        return rawY;

    // if(rawY > 0 && rawY < PK_ADC_DEAD_ZONE)
    //     return 0;

    // if(rawY < 0 && rawY > -(PK_ADC_DEAD_ZONE))
    //     return 0;

    int value = 0;
    if(rawY > cal->y_zero)
    {
        value = (rawY - cal->y_zero) * TRIMUI_AXIS_RANGE / (cal->y_max - cal->y_zero);
        value = TRIMUI_AXIS_SCALE(value);
        if(value > TRIMUI_AXIS_RANGE)
            value = TRIMUI_AXIS_RANGE;

    }

    if(rawY < cal->y_zero)
    {
        value = (rawY - cal->y_zero) * TRIMUI_AXIS_RANGE / (cal->y_zero - cal->y_min);
        value = TRIMUI_AXIS_SCALE(value);
        if(value < -TRIMUI_AXIS_RANGE)
            value = -TRIMUI_AXIS_RANGE;

    }

    return value;
}

int pk_frame_to_axis_z(struct PK_CAL * cal, int rawZ)
{
    if(!cal)
        return rawZ;

    int value = 0;
    value = (rawZ - cal->z_min) * (TRIMUI_AXIS_MAX_TRIGGER - TRIMUI_AXIS_MIN_TRIGGER) / (cal->z_max - cal->z_min);
    value += TRIMUI_AXIS_MIN_TRIGGER;
    value = TRIMUI_AXIS_SCALE_TRIGGER(value);
    if(value > TRIMUI_AXIS_MAX_TRIGGER)
        value = TRIMUI_AXIS_MAX_TRIGGER;
    if(value < TRIMUI_AXIS_MIN_TRIGGER)
        value = TRIMUI_AXIS_MIN_TRIGGER;
    return value;
}


//====================== joypad cal end ======================



int trimui_uart_open(const char *port)
{
    int fd;
    fd = open(port, O_RDWR | O_NOCTTY | O_NDELAY);
    if (fd < 0)
    {
        perror("Can't Open Serial Port");
        return -1;
    }

    if (fcntl(fd, F_SETFL, 0) < 0)
    {
        tprintf("fcntl failed!\n");
        return -1;
    }
    else
    {
        //printf("fcntl=%d\n", fcntl(fd, F_SETFL, 0));
    }
#if 0 // trimui    
    if(0 == isatty(STDIN_FILENO))    
    {    
        tprintf("standard input is not a terminal device\n");    
        return -1;    
    }    
    else    
    {    
        tprintf("isatty success!\n");    
    }
#endif
    tprintf("fd=%d\n", fd);
    return fd;
}

void trimui_uart_Close(int fd)
{
    close(fd);
}

int trimui_uart_set(int fd, int speed, int flow_ctrl, int databits, int stopbits, int parity)
{
    int i;
    int speed_arr[] = {B115200, B19200, B9600, B4800, B2400, B1200, B300};
    int name_arr[] = {115200, 19200, 9600, 4800, 2400, 1200, 300};

    struct termios options;

    if (tcgetattr(fd, &options) != 0)
    {
        perror("SetupSerial 1");
        return -1;
    }

    for (i = 0; i < sizeof(speed_arr) / sizeof(int); i++)
    {
        if (speed == name_arr[i])
        {
            cfsetispeed(&options, speed_arr[i]);
            cfsetospeed(&options, speed_arr[i]);
        }
    }

    options.c_cflag |= CLOCAL;
    options.c_cflag |= CREAD;

    switch (flow_ctrl)
    {

    case 0:
        options.c_cflag &= ~CRTSCTS;
        break;

    case 1:
        options.c_cflag |= CRTSCTS;
        break;
    case 2:
        options.c_cflag |= IXON | IXOFF | IXANY;
        break;
    }

    options.c_cflag &= ~CSIZE;
    switch (databits)
    {
    case 5:
        options.c_cflag |= CS5;
        break;
    case 6:
        options.c_cflag |= CS6;
        break;
    case 7:
        options.c_cflag |= CS7;
        break;
    case 8:
        options.c_cflag |= CS8;
        break;
    default:
        fprintf(stderr, "Unsupported data size\n");
        return -1;
    }

    switch (parity)
    {
    case 'n':
    case 'N':
        options.c_cflag &= ~PARENB;
        options.c_iflag &= ~INPCK;
        break;
    case 'o':
    case 'O':
        options.c_cflag |= (PARODD | PARENB);
        options.c_iflag |= INPCK;
        break;
    case 'e':
    case 'E':
        options.c_cflag |= PARENB;
        options.c_cflag &= ~PARODD;
        options.c_iflag |= INPCK;
        break;
    case 's':
    case 'S':
        options.c_cflag &= ~PARENB;
        options.c_cflag &= ~CSTOPB;
        break;
    default:
        fprintf(stderr, "Unsupported parity\n");
        return -1;
    }

    switch (stopbits)
    {
    case 1:
        options.c_cflag &= ~CSTOPB;
        break;
    case 2:
        options.c_cflag |= CSTOPB;
        break;
    default:
        fprintf(stderr, "Unsupported stop bits\n");
        return -1;
    }
#if 1
    options.c_oflag &= ~OPOST;
    options.c_lflag &= ~(ICANON | ECHO | ECHOE | ISIG);

    // trimui+
    // 0x0D 0x0A
    options.c_iflag &= ~(INLCR | ICRNL | IGNCR);
    options.c_oflag &= ~(ONLCR | OCRNL);

    //trimui for 0x11
    options.c_iflag &= ~(IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON);
#else

    options.c_iflag &= ~(IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON);
    options.c_oflag &= ~OPOST;
    options.c_lflag &= ~(ECHO | ECHONL | ICANON | ISIG | IEXTEN);
    options.c_cflag &= ~(CSIZE | PARENB);
    options.c_cflag |= CS8;

#endif

    options.c_cc[VTIME] = 1;
    options.c_cc[VMIN] = 1;

    tcflush(fd, TCIFLUSH);

    if (tcsetattr(fd, TCSANOW, &options) != 0)
    {
        perror("com set error!\n");
        return -1;
    }
    return 0;
}

int trimui_uart_recv(int fd, char *rcv_buf, int data_len)
{
    int len, fs_sel;
    fd_set fs_read;

    struct timeval time;

    FD_ZERO(&fs_read);
    FD_SET(fd, &fs_read);

    time.tv_sec = 10;
    time.tv_usec = 0;

    fs_sel = select(fd + 1, &fs_read, NULL, NULL, &time);
    if (fs_sel)
    {
        len = read(fd, rcv_buf, data_len);
        return len;
    }

    return -1;
}

int trimui_uart_send(int fd, char *send_buf, int data_len)
{
    int len = 0;

    len = write(fd, send_buf, data_len);
    if (len == data_len)
    {
        tprintf("send data is %s\n", send_buf);
        return len;
    }
    else
    {
        tcflush(fd, TCOFLUSH);
        return -1;
    }
}

void dump_cmd_frame(const char * buf, int len)
{
    int i;
    //printf("dump_cmd_frame: \n");
    for (i = 0; i < len; i++)
    {
        tprintf(" %02X", buf[i] & 0xFF);
    }
    tprintf("\n");
}

#if 0
#define TM_PLAYER_MAGIC         0xFF
#define TM_PLAYER_MAGIC_END     0xFE

enum TM_BTN_MASK_L
{
    TM_BTN_L            = 1 << 0,
    TM_BTN_L2           = 1 << 1,
    TM_BTN_UP           = 1 << 2,
    TM_BTN_LEFT         = 1 << 3,
    TM_BTN_RIGHT        = 1 << 4,
    TM_BTN_DOWN         = 1 << 5,
    TM_BTN_PADDING1     = 1 << 6,   //no key now
    TM_BTN_MENU         = 1 << 7,
};

enum TM_BTN_MASK_R
{
    TM_BTN_R            = 1 << 0,
    TM_BTN_R2           = 1 << 1,
    TM_BTN_X            = 1 << 2,
    TM_BTN_Y            = 1 << 3,
    TM_BTN_A            = 1 << 4,
    TM_BTN_B            = 1 << 5,
    TM_BTN_SELECT       = 1 << 6,
    TM_BTN_START        = 1 << 7,
};

//FF 01 00 07 9A 07 F1 FE
struct TRIMUI_PAD_FRAME
{
    uint8_t magic;
    uint8_t playerIndex;
    uint8_t btn;
    uint8_t axisXH;
    uint8_t axisXL;
    uint8_t axisYH;
    uint8_t axisYL;
    uint8_t magicEnd;
};

#define  TRIMUI_PAD_FRAME_LEN      8  //sizeof(struct TRIMUI_PAD_FRAME)
#else
#define TM_PLAYER_MAGIC         0xFF
#define TM_PLAYER_MAGIC_END     0xFE

// same as RetroArch
// #define RETRO_DEVICE_ID_JOYPAD_B        0
// #define RETRO_DEVICE_ID_JOYPAD_Y        1
// #define RETRO_DEVICE_ID_JOYPAD_SELECT   2
// #define RETRO_DEVICE_ID_JOYPAD_START    3
// #define RETRO_DEVICE_ID_JOYPAD_UP       4
// #define RETRO_DEVICE_ID_JOYPAD_DOWN     5
// #define RETRO_DEVICE_ID_JOYPAD_LEFT     6
// #define RETRO_DEVICE_ID_JOYPAD_RIGHT    7
// #define RETRO_DEVICE_ID_JOYPAD_A        8
// #define RETRO_DEVICE_ID_JOYPAD_X        9
// #define RETRO_DEVICE_ID_JOYPAD_L       10
// #define RETRO_DEVICE_ID_JOYPAD_R       11
// #define RETRO_DEVICE_ID_JOYPAD_L2      12
// #define RETRO_DEVICE_ID_JOYPAD_R2      13
// #define RETRO_DEVICE_ID_JOYPAD_L3      14
// #define RETRO_DEVICE_ID_JOYPAD_R3      15

enum TM_BTN_MASK_UNI
{
    TM_BTN_B        = 1 << 0,
    TM_BTN_Y        = 1 << 1,
    TM_BTN_SELECT   = 1 << 2,
    TM_BTN_START    = 1 << 3,
    TM_BTN_UP       = 1 << 4,
    TM_BTN_DOWN     = 1 << 5,
    TM_BTN_LEFT     = 1 << 6,
    TM_BTN_RIGHT    = 1 << 7,

    TM_BTN_A        = 1 << 8,
    TM_BTN_X        = 1 << 9,
    TM_BTN_L        = 1 << 10,
    TM_BTN_R        = 1 << 11,
    TM_BTN_L2       = 1 << 12,
    TM_BTN_R2       = 1 << 13,
    TM_BTN_L3       = 1 << 14,
    TM_BTN_R3       = 1 << 15,

    TM_BTN_MENU     = 1 << 16,
    TM_BTN_VOL_UP   = 1 << 17,
    TM_BTN_VOL_DOWN = 1 << 18,
    TM_BTN_POWER    = 1 << 19,
    TM_BTN_HOME     = 1 << 20,
    TM_BTN_BACK     = 1 << 21,
    TM_BTN_TRIMUI   = 1 << 22,
    TM_BTN_DIP      = 1 << 23,

    TM_BTN_F1       = 1 << 24,
    TM_BTN_F2       = 1 << 25,
    TM_BTN_F3       = 1 << 26,
    TM_BTN_F4       = 1 << 27,
    TM_BTN_M1       = 1 << 28,
    TM_BTN_M2       = 1 << 29,
    TM_BTN_M3       = 1 << 30,
    TM_BTN_M4       = 1 << 31,
};

//FF 01 00 00 00 00 82 84 00 00 00 00 FE
struct TRIMUI_PAD_FRAME
{
    uint8_t magic;
    uint8_t playerIndex;
    uint8_t btn0;
    uint8_t btn1;
    uint8_t btn2;
    uint8_t btn3;
    uint16_t axisLX;
    uint16_t axisLY;
    uint16_t axisRX;
    uint16_t axisRY;
    uint16_t axisLT;
    uint16_t axisRT;
    uint8_t magicEnd;
};

#define  TRIMUI_PAD_FRAME_LEN      19  //sizeof(struct TRIMUI_PAD_FRAME)
#endif

static struct TRIMUI_PAD_FRAME s_frame_l, s_frame_r, s_last_l, s_last_r;
static uint32_t s_btn32_l = 0;
static uint32_t s_btn32_r = 0;
static uint32_t s_btn32_last_l = 0;
static uint32_t s_btn32_last_r = 0;

// Global serial port file descriptor for shared use
static int s_serial_fd = -1;

struct tm_map
{
	int port; //player1/2/3/4
	int keymask;
	int keycode; //Linux event
};

struct tm_map_axis
{
	int port; //player1/2/3/4
	int keymask;
	int axis; //Linux event
    int value;
};

struct tm_map_turbo
{
	int port; //player1/2/3/4
	int keymask;
	const char * node; // /tmp/trimui_inputd/turbo_a
    const char * label;
};



static struct tm_map_axis s_tm_map_axis_l[] =
{
	{0, TM_BTN_UP,      ABS_HAT0Y, -1},
	{0, TM_BTN_DOWN,    ABS_HAT0Y, 1},
	{0, TM_BTN_LEFT,    ABS_HAT0X, -1},
	{0, TM_BTN_RIGHT,   ABS_HAT0X, 1},
    /* GammaOS: L2 is the button BTN_TL2 (s_tm_map_l), as on the TrimUI
     * Brick; the GammaOS gamepad service drives ABS_BRAKE from it
     * (persist.gammaos.gamepad.btn_axis). Stock sent a 0/255 ABS_Z here. */

// 	{0, RX_1P_UP, ABS_Y, -0x7FFF},
// 	{0, RX_1P_DOWN, ABS_Y, 0x7FFF},
// 	{0, RX_1P_LEFT, ABS_X, -0x7FFF},
// 	{0, RX_1P_RIGHT, ABS_X, 0x7FFF},
};

static struct tm_map_axis s_tm_map_axis_r[] =
{
    /* GammaOS: R2 is the button BTN_TR2 (s_tm_map_r); ABS_GAS comes from the
     * gamepad service (persist.gammaos.gamepad.btn_axis). Stock: 0/255 ABS_RZ. */
    {0, 0, 0, 0},
};

static struct tm_map s_tm_map_l[] =
{
	{0, TM_BTN_L,       BTN_TL},
	{0, TM_BTN_L2,      BTN_TL2},
	/* GammaOS: MENU is Back, as on the TrimUI Brick (stock: BTN_MODE) */
	{0, TM_BTN_MENU,    KEY_BACK},
	{0, TM_BTN_L3,      BTN_THUMBL},
	// {0, TM_BTN_UP,      BTN_UP},
	// {0, TM_BTN_DOWN,    BTN_RIGHT},
	// {0, TM_BTN_LEFT,    BTN_LEFT},
	// {0, TM_BTN_RIGHT,   BTN_RIGHT},
	{0, TM_BTN_F1,      KEY_F1},
	{0, TM_BTN_F2,      KEY_F2},
};

static struct tm_map s_tm_map_r[] =
{
	{0, TM_BTN_R,       BTN_TR},
	{0, TM_BTN_R2,      BTN_TR2},
	{0, TM_BTN_SELECT,  BTN_SELECT},
	{0, TM_BTN_START,   BTN_START},
	{0, TM_BTN_R3,      BTN_THUMBR},
/* GammaOS: straight mapping, each face button reports its own name (stock
 * crossed A/B and X/Y "for xbox", so Android saw A as B). The positional
 * swap is the GammaOS abxy quick setting. */
#if 1
	{0, TM_BTN_A,       BTN_A},
	{0, TM_BTN_B,       BTN_B},
	{0, TM_BTN_X,       BTN_X},
	{0, TM_BTN_Y,       BTN_Y},
#else
    //20231027 for xbox
    {0, TM_BTN_A,       BTN_B},
	{0, TM_BTN_B,       BTN_A},
	{0, TM_BTN_X,       BTN_Y},
	{0, TM_BTN_Y,       BTN_X},
#endif
};

static struct tm_map s_tm_map_r_270[] =
{
	{0, TM_BTN_R,       BTN_TR},
	{0, TM_BTN_R2,      BTN_TR2},
	{0, TM_BTN_SELECT,  BTN_SELECT},
	{0, TM_BTN_START,   BTN_START},
	{0, TM_BTN_R3,      BTN_THUMBR},
    //20231219 for rotate 270
    {0, TM_BTN_A,       BTN_Y},
	{0, TM_BTN_B,       BTN_B},
	{0, TM_BTN_X,       BTN_X},
	{0, TM_BTN_Y,       BTN_A},
};

static int s_rotate_270 = 0;

static uint8_t s_turbo_bits_l = 0;
static uint8_t s_turbo_bits_r = 0;

struct tm_map_turbo s_tm_map_turbo_r[] =
{
    {0, TM_BTN_A, TRIMUI_TMP"/trimui_inputd/turbo_a", "TRIMUI KEY A"},
	{0, TM_BTN_B, TRIMUI_TMP"/trimui_inputd/turbo_b", "TRIMUI KEY B"},
	{0, TM_BTN_X, TRIMUI_TMP"/trimui_inputd/turbo_x", "TRIMUI KEY X"},
	{0, TM_BTN_Y, TRIMUI_TMP"/trimui_inputd/turbo_y", "TRIMUI KEY Y"},
	{0, TM_BTN_R, TRIMUI_TMP"/trimui_inputd/turbo_r", "TRIMUI KEY R"},
    {0, TM_BTN_R2, TRIMUI_TMP"/trimui_inputd/turbo_r2", "TRIMUI KEY R2"},
};

struct tm_map_turbo s_tm_map_turbo_l[] =
{
	{0, TM_BTN_L, TRIMUI_TMP"/trimui_inputd/turbo_l", "TRIMUI KEY L"},
	{0, TM_BTN_L2, TRIMUI_TMP"/trimui_inputd/turbo_l2", "TRIMUI KEY L2"},
};

#define TRIMUI_INPUTD_GRABED          TRIMUI_TMP"/trimui_inputd/grab"
#define TRIMUI_INPUTD_CAL_UPDATE      TRIMUI_TMP"/trimui_inputd/cal_update"
#define TRIMUI_INPUTD_NODE_ROTATE270  TRIMUI_TMP"/trimui_inputd/rotate_270"

static void trimui_check_grab()
{
    static int s_lastGrab = 0;
    int i;
    int grab = 0;
    if(!access(TRIMUI_INPUTD_GRABED, F_OK))
        grab = 1;
    else
        grab = 0;

    if(grab != s_lastGrab)
    {
        if(grab)
            tprintf("trimui inputd handle grab\n");
        else
        {
            tprintf("trimui inputd handle grab release\n");
            for (i = 0; i < ARRAY_SIZE(s_tm_map_l); i++)
            {
                trimui_vkey(s_tm_map_l[i].port, s_tm_map_l[i].keycode, 0);
            }
            for (i = 0; i < ARRAY_SIZE(s_tm_map_r); i++)
            {
                trimui_vkey(s_tm_map_r[i].port, s_tm_map_r[i].keycode, 0);
            }
        }
    }
    s_lastGrab = grab; 
}

static void trimui_check_rotate_settting()
{
    if(!access(TRIMUI_INPUTD_NODE_ROTATE270, F_OK))
        s_rotate_270 = 1;
    else
        s_rotate_270 = 0;    
}

static void trimui_check_turbo_settting()
{
    int i;
    for(i = 0; i < ARRAY_SIZE(s_tm_map_turbo_l); i++)
    {
        if(!access(s_tm_map_turbo_l[i].node, F_OK))
        {
            if(!(s_turbo_bits_l & s_tm_map_turbo_l[i].keymask))
                tprintf("enable turbo: %s\n", s_tm_map_turbo_l[i].label);
            s_turbo_bits_l |= s_tm_map_turbo_l[i].keymask;
        }
        else
        {
            if(s_turbo_bits_l & s_tm_map_turbo_l[i].keymask)
                tprintf("disable turbo:%s\n", s_tm_map_turbo_l[i].label);
            s_turbo_bits_l &= ~(s_tm_map_turbo_l[i].keymask);
        }
    }

    for(i = 0; i < ARRAY_SIZE(s_tm_map_turbo_r); i++)
    {
        if(!access(s_tm_map_turbo_r[i].node, F_OK))
        {
            if(!(s_turbo_bits_r & s_tm_map_turbo_r[i].keymask))
                tprintf("enable turbo: %s\n", s_tm_map_turbo_r[i].label);
            s_turbo_bits_r |= s_tm_map_turbo_r[i].keymask;
        }
        else
        {
            if(s_turbo_bits_r & s_tm_map_turbo_r[i].keymask)
                tprintf("disable turbo:%s\n", s_tm_map_turbo_r[i].label);
            s_turbo_bits_r &= ~(s_tm_map_turbo_r[i].keymask);
        }
    }
}

static void trimui_check_calibrate_update()
{
    if(!access(TRIMUI_INPUTD_CAL_UPDATE, F_OK))
    {
        //FIXME: mutex lock
        tprintf("calibrate update\n");
        s_cal_l = pk_read_cal_config(JOYPAD_CONFIG_FILE_LEFT);
        s_cal_r = pk_read_cal_config(JOYPAD_CONFIG_FILE_RIGHT);  
    }
    unlink(TRIMUI_INPUTD_CAL_UPDATE);
}


static void trimui_do_turbo_r()
{
    int i;
    static int s_toggle = 0;
    uint8_t mask = 0;
//    uint8_t btn = s_frame_r.btn;
//    for(int i = TM_BTN_R; i <= TM_BTN_START; i++)
    for(i = 0; i <= 7; i++)
    {
        mask = 1 << i;
        if((s_btn32_r & mask) && (s_turbo_bits_r & mask))
        {
            if(s_toggle)
                s_btn32_r &= ~mask;
        }
    }
    s_toggle = !s_toggle;
}

static void trimui_do_turbo_l()
{
    int i;
    static int s_toggle = 0;
    uint8_t mask = 0;
//    uint8_t btn = s_frame_l.btn;
//    for(int i = TM_BTN_R; i <= TM_BTN_START; i++)
    for(i = 0; i <= 7; i++)
    {
        mask = 1 << i;
        if((s_btn32_l & mask) && (s_turbo_bits_l & mask))
        {
            if(s_toggle)
                s_btn32_l &= ~mask;
        }
    }
    s_toggle = !s_toggle;
}

static int key_pressed_l(int key_mask)
{
    if(s_btn32_l & key_mask && !(s_btn32_last_l & key_mask))
        return 1;
    return 0;
}

static int key_released_l(int key_mask)
{
    if(s_btn32_last_l & key_mask && !(s_btn32_l & key_mask))
        return 1;
    return 0;
}

static int key_pressed_r(int key_mask)
{
    if(s_btn32_r & key_mask && !(s_btn32_last_r & key_mask))
        return 1;
    return 0;
}

static int key_released_r(int key_mask)
{
    if(s_btn32_last_r & key_mask && !(s_btn32_r & key_mask))
        return 1;
    return 0;
}

static int report_axis_l()
{
    int x, y, z;
    static int lastX = -1;
    static int lastY = -1;
#ifdef TRIMUI_ENABLE_ANALOG_TRIGGER
    static int lastZ = 0;
#endif
    // x = s_frame_l.axisXH << 8 | s_frame_l.axisXL;
    // y = s_frame_l.axisYH << 8 | s_frame_l.axisYL;
    x = s_frame_l.axisLX;
    y = s_frame_l.axisLY;
    z = s_frame_l.axisLT;
    //trimui_vaxis(0, ABS_Y, value);

    if(DEBUG_AXIS) tprintf("Left :\t%d,%d,%d ->", x, y, z);
    x = pk_frame_to_axis_x(&s_cal_l, x);
    y = pk_frame_to_axis_y(&s_cal_l, y);
    z = pk_frame_to_axis_z(&s_cal_l, z);

    if((x * x + y * y) < PK_ADC_DEAD_ZONE_SQUA)
    {
        x = 0;
        y = 0;
    }
    if(DEBUG_AXIS) tprintf(" %d,%d,%d \t\t", x, y,z);

    if(abs(x - lastX) > PK_REPORT_THRESHOLD)
    {
        // if(abs(x) < TRIMUI_AXIS_RANGE)
            trimui_vaxis(0, ABS_X, x);
        lastX = x;
    }

    if(abs(y - lastY) > PK_REPORT_THRESHOLD)
    {
        // if(abs(y) < TRIMUI_AXIS_RANGE)
            trimui_vaxis(0, ABS_Y, -y);
        lastY = y;
    }

#ifdef TRIMUI_ENABLE_ANALOG_TRIGGER
    if(abs(z - lastZ) > PK_REPORT_THRESHOLD_TRIGGER)
    {
        trimui_vaxis(0, ABS_Z, z);
        lastZ = z;
    }
#endif
    return 0;
}

static int report_axis_r()
{
    int x, y, z;
    static int lastX = -1;
    static int lastY = -1;
#ifdef TRIMUI_ENABLE_ANALOG_TRIGGER
    static int lastZ = 0;
#endif
    // x = s_frame_r.axisXH << 8 | s_frame_r.axisXL;
    // y = s_frame_r.axisYH << 8 | s_frame_r.axisYL;
    x = s_frame_r.axisRX;
    y = s_frame_r.axisRY;
    z = s_frame_r.axisRT;

    if(DEBUG_AXIS) tprintf("Right:\t%d,%d,%d ->", x, y, z);
    x = pk_frame_to_axis_x(&s_cal_r, x);
    y = pk_frame_to_axis_y(&s_cal_r, y);
    z = pk_frame_to_axis_z(&s_cal_r, z);

    if((x * x + y * y) < PK_ADC_DEAD_ZONE_SQUA)
    {
        x = 0;
        y = 0;
    }
    if(DEBUG_AXIS) tprintf(" %d,%d %d\n", x, y, z);

    if(abs(x - lastX) > PK_REPORT_THRESHOLD)
    {
        trimui_vaxis(0, ABS_RX, x);
        lastX = x;
    }

    if(abs(y - lastY) > PK_REPORT_THRESHOLD)
    {
        trimui_vaxis(0, ABS_RY, -y);
        lastY = y;
    }
#ifdef TRIMUI_ENABLE_ANALOG_TRIGGER
    if(abs(z - lastZ) > PK_REPORT_THRESHOLD_TRIGGER)
    {
        trimui_vaxis(0, ABS_RZ, z);
        lastZ = z;
    }
#endif
    return 0;
}



#define SYSTEM_SUSPEND_FLAG      TRIMUI_TMP"/system_suspend"
#define SYSTEM_STAY_ALIVE_FLAG   TRIMUI_TMP"/stay_alive"

static void trimui_parse_input_left(const char * cmd, int len)
{
    int i;
    if(access(SYSTEM_SUSPEND_FLAG, F_OK) == 0 && access(SYSTEM_STAY_ALIVE_FLAG, F_OK) != 0) return;

    //printf("len=%d, size=%d\n", len, sizeof(s_frame));
    if(len < TRIMUI_PAD_FRAME_LEN)
        return;

    //FIXME: check frame shift finding 0xFF/0xFE, seems no issue now 19200 rate.
    memcpy(&s_frame_l, cmd, sizeof(s_frame_l));
    if(s_frame_l.magic != TM_PLAYER_MAGIC 
      ||s_frame_l.magicEnd != TM_PLAYER_MAGIC_END)
      return;

    s_btn32_l = (uint32_t)(s_frame_l.btn3) << 24 
               | (uint32_t)(s_frame_l.btn2) << 16 
               | (uint32_t)(s_frame_l.btn1) << 8 
               | s_frame_l.btn0;
// tprintf("s_btn32_l:0x%08X\n", s_btn32_l);
    trimui_do_turbo_l();

	for (i = 0; i < ARRAY_SIZE(s_tm_map_l); i++)
	{
		if(key_pressed_l(s_tm_map_l[i].keymask))
			trimui_vkey(s_tm_map_l[i].port, s_tm_map_l[i].keycode, 1);
		if(key_released_l(s_tm_map_l[i].keymask))
			trimui_vkey(s_tm_map_l[i].port, s_tm_map_l[i].keycode, 0);
	}
    for (i = 0; i < ARRAY_SIZE(s_tm_map_axis_l); i++)
	{
		if(key_pressed_l(s_tm_map_axis_l[i].keymask))
			trimui_vaxis(s_tm_map_axis_l[i].port, s_tm_map_axis_l[i].axis, s_tm_map_axis_l[i].value);
		if(key_released_l(s_tm_map_axis_l[i].keymask))
			trimui_vaxis(s_tm_map_axis_l[i].port, s_tm_map_axis_l[i].axis, 0);
	}
    report_axis_l();
    s_last_l = s_frame_l;
    s_btn32_last_l = s_btn32_l;

    memcpy(&s_frame_r, cmd, sizeof(s_frame_r));
    if(s_frame_r.magic != TM_PLAYER_MAGIC 
      ||s_frame_r.magicEnd != TM_PLAYER_MAGIC_END)
      return;    
    s_btn32_r = (uint32_t)(s_frame_r.btn3) << 24 
               | (uint32_t)(s_frame_r.btn2) << 16 
               | (uint32_t)(s_frame_r.btn1) << 8 
               | s_frame_r.btn0;    
    trimui_do_turbo_r();

    if(s_rotate_270)
    {
        for (i = 0; i < ARRAY_SIZE(s_tm_map_r_270); i++)
        {
            if(key_pressed_r(s_tm_map_r_270[i].keymask))
                trimui_vkey(s_tm_map_r_270[i].port, s_tm_map_r_270[i].keycode, 1);
            if(key_released_r(s_tm_map_r_270[i].keymask))
                trimui_vkey(s_tm_map_r_270[i].port, s_tm_map_r_270[i].keycode, 0);
        }
    }
    else
    {
        for (i = 0; i < ARRAY_SIZE(s_tm_map_r); i++)
        {
            if(key_pressed_r(s_tm_map_r[i].keymask))
                trimui_vkey(s_tm_map_r[i].port, s_tm_map_r[i].keycode, 1);
            if(key_released_r(s_tm_map_r[i].keymask))
                trimui_vkey(s_tm_map_r[i].port, s_tm_map_r[i].keycode, 0);
        }
    }

    for (i = 0; i < ARRAY_SIZE(s_tm_map_axis_r); i++)
	{
		if(key_pressed_r(s_tm_map_axis_r[i].keymask))
			trimui_vaxis(s_tm_map_axis_r[i].port, s_tm_map_axis_r[i].axis, s_tm_map_axis_r[i].value);
		if(key_released_r(s_tm_map_axis_r[i].keymask))
			trimui_vaxis(s_tm_map_axis_r[i].port, s_tm_map_axis_r[i].axis, 0);
	}
    report_axis_r();
    s_last_r = s_frame_r;
    s_btn32_last_r = s_btn32_r;
}

static pthread_t s_ntid_left, s_ntid_right;
char s_rcv_buf_l[1024];
char s_rcv_buf_r[1024];

/* GammaOS: frame reassembly. The MCU streams 19-byte reports
 * (FF .. FE) at about 61 Hz. Reads return whatever bytes have arrived, so
 * keep the bytes between reads, find each FF that has its FE 18 bytes later,
 * and handle every complete report as soon as it lands. A stray or lost byte
 * only costs the report it hit; the next FF puts the reader back in step. */
static uint8_t s_acc[TRIMUI_PAD_FRAME_LEN * 8];
static int s_acc_len = 0;

static void trimui_feed_bytes(const uint8_t *buf, int len)
{
    while (len > 0)
    {
        int room = (int)sizeof(s_acc) - s_acc_len;
        int n = len < room ? len : room;
        memcpy(s_acc + s_acc_len, buf, n);
        s_acc_len += n;
        buf += n;
        len -= n;

        int pos = 0;
        while (s_acc_len - pos >= TRIMUI_PAD_FRAME_LEN)
        {
            if (s_acc[pos] == TM_PLAYER_MAGIC &&
                s_acc[pos + TRIMUI_PAD_FRAME_LEN - 1] == TM_PLAYER_MAGIC_END)
            {
                trimui_parse_input_left((const char *)(s_acc + pos), TRIMUI_PAD_FRAME_LEN);
                pos += TRIMUI_PAD_FRAME_LEN;
            }
            else
            {
                pos++;
            }
        }
        if (pos > 0)
        {
            memmove(s_acc, s_acc + pos, s_acc_len - pos);
            s_acc_len -= pos;
        }
    }
}

static void * trimui_poll_thread_left()
{
    int len;

    // Check if global serial port is available
    if (s_serial_fd < 0) {
        tprintf("Global serial port not available\n");
        return NULL;
    }

    while (1)
    {
        len = trimui_uart_recv(s_serial_fd, s_rcv_buf_l, sizeof(s_rcv_buf_l));
#if 0
		printf("left  data: ");
		for (int i = 0; i < len; i++)
		{
			printf("%02X ", s_rcv_buf_l[i]);
		}
		printf("\n");
#endif
        if (len > 0)
        {
            /* GammaOS: every report, no sleep (was: first report of the chunk,
             * then 16 ms asleep, so input ran one to two reports late) */
            trimui_feed_bytes((const uint8_t *)s_rcv_buf_l, len);
        }
        else
        {
            tprintf("cannot receive data\n");
        }
    }
    // Serial port will be closed in main function
    return NULL;
}

#if 1
static void trimui_test_rgb_led()
{
	char default_buffer[] = 
	{
		0xFE, 0xEF, 0xEF, 0xFE,
		0x58, 0x00,			//22*4=88 //58		
		0xFF, 0x30, 0x30, 0x30, 
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,

		0xFF, 0x30, 0x30, 0x30, //LED11 
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,

		0xFF, 0x30, 0x30, 0x30,
		0xFF, 0x30, 0x30, 0x30,	

		0x5A, 0xA5, 0xA5, 0x5A
	};

	// Use global serial port file descriptor
	if (s_serial_fd < 0) {
		printf("Global UART not available for RGB LED test\n");
		return;
	}
	
	if (trimui_uart_send(s_serial_fd, default_buffer, sizeof(default_buffer)) < 0) {
		printf("Failed to send RGB LED test data\n");
	}
	
	usleep(50000); // Increased delay to ensure GPIO stability
}
#endif

/* GammaOS: the function switch. On the Brick Pro U it is not in the MCU
 * report (bit 23 stays 0); the touch driver exposes it as
 * /sys/class/fn_key/fn_key_gpio/fn ("fn_key=0" / "fn_key=1"). Report it the
 * way the TrimUI Brick's GammaOS daemon reports its slider: EV_SW
 * SW_TABLET_MODE with the raw level, the current position at start, then
 * every change. The GammaOS gamepad service passes it on and the home and
 * the framework act on it (persist.gammaos.rotate.key_type=5, key_code=1).
 * There is no event for it, so it is read ten times a second; one read is a
 * GPIO level, a few microseconds. */
#define TRIMUI_FN_SWITCH_NODE "/sys/class/fn_key/fn_key_gpio/fn"

static int trimui_read_fn_switch(int fd)
{
    char buf[32];
    ssize_t n = pread(fd, buf, sizeof(buf) - 1, 0);
    if (n <= 0) return -1;
    buf[n] = '\0';
    for (ssize_t i = n - 1; i >= 0; i--)
    {
        if (buf[i] == '0' || buf[i] == '1') return buf[i] - '0';
    }
    return -1;
}

static void * trimui_fn_switch_thread(void *arg)
{
    (void)arg;
    int fd = open(TRIMUI_FN_SWITCH_NODE, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NULL;
    int last = -1;
    while (1)
    {
        int v = trimui_read_fn_switch(fd);
        if (v >= 0 && v != last)
        {
            trimui_vsw(0, SW_TABLET_MODE, v);
            last = v;
        }
        usleep(100 * 1000);
    }
    return NULL;
}

static pthread_t s_ntid_fn;

static void trimui_start_pad_thread()
{
    pthread_create(&s_ntid_fn, NULL, trimui_fn_switch_thread, NULL);
    pthread_create(&s_ntid_left, NULL, trimui_poll_thread_left, NULL);
    //pthread_create(&s_ntid_right, NULL, trimui_poll_thread_right, NULL);
}

/* GammaOS: write the rails directly (stock forked four shells every second)
 * and only the MCU ones; the LED rails (LED_POWER_GPIO, SUB_FAN_EN) belong to
 * gammargb, which turns them off with the lights. */
static void trimui_write_rail(const char *name)
{
	char path[128];
	snprintf(path, sizeof(path), "/sys/class/led_switch/ledswitch/%s", name);
	int fd = open(path, O_WRONLY | O_CLOEXEC);
	if (fd < 0) return;
	(void)!write(fd, "1", 1);
	close(fd);
}

static void trimui_init_power_gpio()
{
	trimui_write_rail("IO_CTRL_EN");
	trimui_write_rail("MCU_POWER_GPIO");
	//system("echo 463 > /sys/class/gpio/export");
	//system("echo -n out > /sys/class/gpio/gpio463/direction");
	//system("echo -n 1 > /sys/class/gpio/gpio463/value");
}

int main()
{
    //printf("TRIMUI Input Daemon %s\n", __DATE__);
    // system("mkdir -m 777 -p /dev/trimui_inputd"); //TRIMUI_TMP"/trimui_inputd
    system("mkdir -m 777 -p "TRIMUI_TMP"/trimui_inputd");
    memset(&s_frame_l, 0, sizeof(s_frame_l));
    memset(&s_frame_r, 0, sizeof(s_frame_r));
    memset(&s_last_l,  0, sizeof(s_last_l));
    memset(&s_last_r,  0, sizeof(s_last_r));

    
    trimui_init_power_gpio(); /* GammaOS: power the MCU before opening its port */
    usleep(100000); // Add delay to ensure GPIO power is stable

    // Open and configure serial port for shared use
    s_serial_fd = trimui_uart_open("/dev/ttyMCU1");
    if (s_serial_fd < 0) {
        tprintf("Failed to open serial port for shared use\n");
        return 1;
    }
    
    if (trimui_uart_set(s_serial_fd, 115200, 0, 8, 1, 'N') < 0) {
        tprintf("Failed to set serial port parameters\n");
        trimui_uart_Close(s_serial_fd);
        s_serial_fd = -1;
        return 1;
    }

    s_cal_l = pk_read_cal_config(JOYPAD_CONFIG_FILE_LEFT);
    s_cal_r = pk_read_cal_config(JOYPAD_CONFIG_FILE_RIGHT);
    trimui_setup_xpad(0); //player1 only
    trimui_start_pad_thread();
    /* GammaOS: no TrimUI hotkey thread (it launched TrimUI's OSD and launcher
     * apps on HOME); the GammaOS home handles HOME itself. */

    while (1)
    {
        usleep(1 * 1000 * 1000);
		trimui_init_power_gpio();
        trimui_check_turbo_settting();
        trimui_check_rotate_settting();
        trimui_check_grab();
        //trimui_test_rgb_led(); //fix pengbin 20260414
    }

    // Close serial port before exiting
    if (s_serial_fd >= 0) {
        trimui_uart_Close(s_serial_fd);
        s_serial_fd = -1;
    }
    
    return 0;
}
